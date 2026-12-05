// Pure rules for credit bills — no database, so they can be tested directly.

const { ApiError } = require('../../middleware/errorHandler');

function round2(n) {
  return Math.round(Number(n) * 100) / 100;
}

// The one invariant every billing path shares: what was actually collected plus what was put on
// credit must equal what the bill asked for. `owed` is the bill total net of any advance already
// held. Returns the normalised credit amount.
function checkCreditSplit({ owed, collected, creditAmount, offlineReplay = false }) {
  const credit = round2(creditAmount || 0);
  if (credit < 0) throw new ApiError('Credit amount can’t be negative.', 400, 'creditAmount');
  if (credit === 0) return 0;
  if (credit > round2(owed) + 0.005) {
    throw new ApiError(`Credit can’t exceed the amount due (₹${round2(owed)}).`, 400, 'creditAmount');
  }
  const drift = round2(round2(collected) + credit - round2(owed));
  if (Math.abs(drift) > 0.005 && !offlineReplay) {
    throw new ApiError(
      `Collected ₹${round2(collected)} plus credit ₹${credit} must equal the amount due ₹${round2(owed)}.`,
      409,
      'creditAmount'
    );
  }
  return credit;
}

// Oldest bills first. `entries` are open credit entries ({id, amount, paidAmount, dueDate, createdAt}).
// With manual allocations ({entryId, amount}) they are validated instead of generated.
function allocateReceipt(entries, amount, manual) {
  const total = round2(amount);
  const open = entries
    .map((e) => ({ ...e, remaining: round2(e.amount - e.paidAmount) }))
    .filter((e) => e.remaining > 0);
  const byId = new Map(open.map((e) => [e.id, e]));

  if (Array.isArray(manual) && manual.length > 0) {
    const seen = new Set();
    let sum = 0;
    for (const a of manual) {
      const entry = byId.get(a.entryId);
      if (!entry || seen.has(a.entryId)) throw new ApiError('One of the selected bills is not open for payment.', 400, 'allocations');
      seen.add(a.entryId);
      const part = round2(a.amount);
      if (part <= 0 || part > entry.remaining + 0.005) {
        throw new ApiError(`Amount for a bill can’t exceed its balance (₹${entry.remaining}).`, 400, 'allocations');
      }
      sum = round2(sum + part);
    }
    if (Math.abs(sum - total) > 0.005) throw new ApiError('The amounts given to each bill must add up to the amount received.', 400, 'allocations');
    return manual.map((a) => ({ entryId: a.entryId, amount: round2(a.amount) }));
  }

  const ordered = [...open].sort((a, b) => {
    const ad = a.dueDate || a.createdAt || '';
    const bd = b.dueDate || b.createdAt || '';
    return String(ad) < String(bd) ? -1 : String(ad) > String(bd) ? 1 : a.id - b.id;
  });
  const out = [];
  let left = total;
  for (const e of ordered) {
    if (left <= 0) break;
    const part = round2(Math.min(left, e.remaining));
    out.push({ entryId: e.id, amount: part });
    left = round2(left - part);
  }
  if (left > 0.005) {
    const due = round2(open.reduce((s, e) => s + e.remaining, 0));
    throw new ApiError(`Received amount exceeds what is owed (₹${due}).`, 400, 'amount');
  }
  return out;
}

function entryStatus(amount, paid) {
  if (round2(paid) <= 0) return 'OPEN';
  return round2(paid) >= round2(amount) ? 'SETTLED' : 'PARTIAL';
}

// Days past the due date (or past the bill date if none), bucketed for the ageing report.
function ageBucket(daysOverdue) {
  if (daysOverdue <= 0) return 'current';
  if (daysOverdue <= 30) return 'd1_30';
  if (daysOverdue <= 60) return 'd31_60';
  if (daysOverdue <= 90) return 'd61_90';
  return 'd90plus';
}

function dueDateFor(creditDays, from = new Date(), explicit) {
  if (explicit) return explicit;
  if (!creditDays || creditDays <= 0) return null;
  const d = new Date(from);
  d.setDate(d.getDate() + Number(creditDays));
  return d.toISOString().slice(0, 10);
}

module.exports = { round2, checkCreditSplit, allocateReceipt, entryStatus, ageBucket, dueDateFor };
