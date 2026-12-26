// Copies the property's real records (invoices, bar bills, other income,
// credit recoveries, refunds, expenses) into the voucher book as vouchers.
// Read through the Accounts ledger services, so the figures are the ones the
// Accounts section already shows. Idempotent: ids are derived from the source
// record, so a second run adds what is new and refreshes imported vouchers whose figures changed, but never overwrites a voucher
// the user has since cancelled. Advances, bill payments and OTA payouts are
// left out on purpose: each bill's payment is created with the bill, so
// importing them as well would count the money twice. An advance is imported as money held; the bill
// that used it gets an adjustment for the advance and a receipt only for the rest.
const crypto = require('crypto');
const { getPool, sql } = require('../../config/connection');
const accounts = require('../accounts/accounts.service');
const logic = require('../accounts/accounts.logic');
const { INVOICE_COLUMNS, istDate } = require('../reports/sales');

const MODE = { CASH: 'Cash', UPI: 'UPI', CARD: 'Card', BANK_TRANSFER: 'Bank transfer', CHEQUE: 'Bank transfer', WALLET: 'UPI', OTHER: 'Bank transfer', UNRECORDED: 'Cash' };
const HEAD = { ROOM: 'Room', EVENT: 'Event', RESTAURANT: 'Food', BAR: 'Liquor', OTHER: 'Other services' };
const PFX = { sale: 'INV', receipt: 'RCT', refund: 'RFD', income: 'OI', expense: 'EXP', vpay: 'VPY' };
const r2 = (x) => Math.round((Number(x) || 0) * 100) / 100;

function account(mode, cfg, out) {
  if (mode === 'Cash') return `Cash · ${cfg.counters[0]}`;
  if (mode === 'Bank transfer' || out) return `Bank · ${cfg.banks[0]}`;
  return 'UPI/Card clearing';
}

const OTA_NAME = { makemytrip: 'MakeMyTrip', goibibo: 'Goibibo', gommt: 'Goibibo', agoda: 'Agoda', 'booking.com': 'Booking.com', expedia: 'Expedia' };
const otaName = (c) => OTA_NAME[String(c).toLowerCase()] || String(c).replace(/^./, (x) => x.toUpperCase());

// Which booking or function each advance belongs to, so balances are kept per booking and not
// per guest name (two guests can share a name), plus the part of an advance the house kept on a cancellation.
const intList = (a) => [...new Set(a.map(Number).filter((n) => Number.isInteger(n) && n > 0))].join(',') || '0';
async function advanceFacts(pool, lodgeId, from, to, entries, invoices) {
  const at = (type) => entries.filter((e) => e.sourceType === type).map((e) => e.sourceId);
  const req = () => pool.request().input('l', sql.BigInt, lodgeId).input('f', sql.Date, from).input('t', sql.Date, to);
  const rec = await req().query(`SELECT id, booking_id, event_booking_id FROM dbo.advance_receipts WHERE lodge_id = @l AND id IN (${intList(at('ADVANCE_RECEIPT'))})`);
  const bkIds = [...rec.recordset.map((r) => r.booking_id), ...at('BOOKING_ADVANCE'), ...at('BOOKING_REFUND'), ...at('OTA_PAYOUT'), ...invoices.map((i) => i.booking_id)];
  const evIds = [...rec.recordset.map((r) => r.event_booking_id), ...at('EVENT_REFUND'), ...invoices.map((i) => i.event_booking_id)];
  const [bks, evs, fb, fe] = await Promise.all([
    req().query(`SELECT id, booking_number AS no, CONVERT(varchar(10), check_in_date, 23) AS due, channel, external_booking_id AS ext, ISNULL(ota_prepaid_amount, 0) AS pre FROM dbo.bookings WHERE lodge_id = @l AND id IN (${intList(bkIds)})`),
    req().query(`SELECT id, event_number AS no, CONVERT(varchar(10), DATEADD(minute, 330, start_at), 23) AS due FROM dbo.event_bookings WHERE lodge_id = @l AND id IN (${intList(evIds)})`),
    req().query(`SELECT id, guest_name AS party, booking_number AS no, cancellation_charge AS amount, CONVERT(varchar(10), DATEADD(minute, 330, cancelled_at), 23) AS d
                 FROM dbo.bookings WHERE lodge_id = @l AND status = 'CANCELLED' AND cancellation_charge > 0 AND ISNULL(advance_amount, 0) > 0
                   AND CAST(DATEADD(minute, 330, cancelled_at) AS DATE) BETWEEN @f AND @t`),
    req().query(`SELECT id, organiser_name AS party, event_number AS no, cancellation_charge AS amount, CONVERT(varchar(10), DATEADD(minute, 330, cancelled_at), 23) AS d
                 FROM dbo.event_bookings WHERE lodge_id = @l AND status = 'CANCELLED' AND cancellation_charge > 0 AND ISNULL(advance_amount, 0) > 0
                   AND CAST(DATEADD(minute, 330, cancelled_at) AS DATE) BETWEEN @f AND @t`),
  ]);
  const book = new Map(bks.recordset.map((r) => [Number(r.id), { bk: `B${r.id}`, no: r.no || '', due: r.due || '', ch: r.channel || '', ext: r.ext || '', pre: Number(r.pre) || 0 }]));
  const event = new Map(evs.recordset.map((r) => [Number(r.id), { bk: `E${r.id}`, no: r.no || '', due: r.due || '' }]));
  const receipt = new Map(rec.recordset.map((r) => [Number(r.id), r.booking_id != null ? book.get(Number(r.booking_id)) : event.get(Number(r.event_booking_id))]));
  const inv = new Map(invoices.map((i) => [Number(i.id), i.booking_id != null ? book.get(Number(i.booking_id)) : i.event_booking_id != null ? event.get(Number(i.event_booking_id)) : null]));
  return {
    inv,
    of: (type, id) => {
      const k = Number(id);
      if (type === 'ADVANCE_RECEIPT') return receipt.get(k) || null;
      if (type === 'BOOKING_ADVANCE' || type === 'BOOKING_REFUND' || type === 'OTA_PAYOUT') return book.get(k) || null;
      if (type === 'EVENT_REFUND') return event.get(k) || null;
      return null;
    },
    forfeits: [
      ...fb.recordset.map((r) => ({ bk: `B${r.id}`, kind: 'Room booking', party: r.party, no: r.no || '', amount: Number(r.amount), d: r.d })),
      ...fe.recordset.map((r) => ({ bk: `E${r.id}`, kind: 'Event', party: r.party, no: r.no || '', amount: Number(r.amount), d: r.d })),
    ],
  };
}
// Payroll: what the staff module holds per employee. Each salary sheet, advance and payment is read here and turned into staff vouchers,
// so the staff ledger is built from the real records. The generic expense rows the app writes for the same salaries and advances are left out (see skip).
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
async function staffFacts(pool, lodgeId, from, to) {
  const req = () => pool.request().input('l', sql.BigInt, lodgeId);
  const [ent, adv] = await Promise.all([
    req().query(`SELECT s.id, s.employee_id AS emp, e.name, e.designation AS desig, CONVERT(varchar(10), s.period, 23) AS period, s.base_salary AS base, s.bonus, s.deductions,
                        s.advance_recovered AS recovered, s.net_amount AS net, x.id AS xid, x.amount_paid AS xpaid, x.payment_method AS xmethod, CONVERT(varchar(10), x.expense_date, 23) AS xdate
                 FROM dbo.acc_salary_entries s JOIN dbo.acc_employees e ON e.id = s.employee_id
                 LEFT JOIN dbo.expenses x ON x.salary_entry_id = s.id WHERE s.lodge_id = @l`),
    req().query(`SELECT a.id, a.employee_id AS emp, e.name, e.designation AS desig, CONVERT(varchar(10), a.advance_date, 23) AS d, a.amount, a.reason, a.settled_amount AS sa, a.settled_kind AS sk,
                        CONVERT(varchar(10), a.settled_date, 23) AS sd, a.settled_method AS sm, x.id AS xid, x.payment_method AS xmethod, x.amount_paid AS xpaid, CONVERT(varchar(10), x.expense_date, 23) AS xdate
                 FROM dbo.acc_salary_advances a JOIN dbo.acc_employees e ON e.id = a.employee_id
                 LEFT JOIN dbo.expenses x ON x.salary_advance_id = a.id WHERE a.lodge_id = @l`),
  ]);
  const xids = [...ent.recordset, ...adv.recordset].map((r) => r.xid).filter((x) => x != null);
  const pr = await req().query(`SELECT expense_id, amount, payment_method AS method, reference_number AS ref, CONVERT(varchar(10), paid_date, 23) AS d FROM dbo.expense_payments WHERE expense_id IN (${intList(xids)}) ORDER BY paid_date, id`);
  const pays = new Map();
  for (const p of pr.recordset) pays.set(Number(p.expense_id), [...(pays.get(Number(p.expense_id)) || []), { amount: Number(p.amount), method: p.method, d: p.d, ref: p.ref || '' }]);
  // An older expense has no payment rows, only a method and the amount paid: treat that as one payment on its date.
  const paid = (r) => (r.xid == null ? [] : pays.get(Number(r.xid)) || (Number(r.xpaid) > 0 ? [{ amount: Number(r.xpaid), method: r.xmethod, d: r.xdate, ref: '' }] : []));
  const within = (d) => d >= from && d <= to;
  return {
    skip: new Set(xids.map(Number)),
    entries: ent.recordset.map((r) => {
      const [y, m] = r.period.split('-').map(Number);
      const monthEnd = new Date(Date.UTC(y, m, 0)).toISOString().slice(0, 10);
      const pay = paid(r);
      const first = pay.map((p) => p.d).sort()[0];
      return { ...r, label: `${MONTHS[m - 1]} ${y}`, date: first && first < monthEnd ? first : monthEnd, pay: pay.filter((p) => within(p.d)) };
    }).filter((r) => within(r.date) || r.pay.length),
    advances: adv.recordset.map((r) => ({ ...r, pay: paid(r).slice(0, 1) })).filter((r) => within(r.d) || (r.sd && within(r.sd))),
  };
}
const bkFields = (m) => (m ? { bk: m.bk, bkNo: m.no, ...(m.due ? { due: m.due } : {}) } : {});

function buildVouchers(sales, money, expenses, cfg, advances = new Map(), discounts = new Map(), channels = new Map(), times = new Map(), vats = new Map(), sacs = {}, voided = [], advx = { of: () => null, inv: new Map(), forfeits: [] }, staff = { skip: new Set(), entries: [], advances: [] }) {
  const out = [];
  out.dead = []; // earlier imports of rows the staff vouchers now replace
  const seen = new Map();
  const add = (id, type, no, f) => out.push({ id, type, no, status: 'active', by: 'App import', imported: 1, at: out.length, ...f });
  const key = (...p) => {
    const k = p.join('|');
    const n = (seen.get(k) || 0) + 1;
    seen.set(k, n);
    return `app-${crypto.createHash('sha1').update(`${k}|${n}`).digest('hex').slice(0, 16)}`;
  };
  const walk = (ledger) => (ledger.days || []).flatMap((d) => d.entries);
  // Platform facts on the bill. The expected commission is stored once per booking (on its first section), so it is never counted twice.
  const comDone = new Set();
  const otaFields = (id) => {
    const c = channels.get(id);
    if (!c) return {};
    const f = { ...(c.ext ? { extId: c.ext } : {}), pah: !!c.pah, ...(c.ci ? { ci: c.ci, co: c.co, nights: c.nights } : {}) };
    if (c.com > 0 && !comDone.has(id)) { comDone.add(id); f.commission = c.com; }
    return f;
  };

  const left = new Map([...advances].map(([k, v]) => [k, v.adv]));
  // A bill's discount is stored once for the whole bill; share it across the sections it sold, by amount.
  const remAmt = new Map();
  for (const e of walk(sales)) if (e.sourceType === 'INVOICE' && !e.isManual) remAmt.set(e.sourceId, r2((remAmt.get(e.sourceId) || 0) + e.amount));
  const remDisc = new Map(discounts);
  for (const e of walk(sales)) {
    if (e.isManual || e.status === 'CANCELLED' || !(e.amount > 0)) continue;
    let disc = 0;
    if (e.sourceType === 'INVOICE' && remDisc.get(e.sourceId) > 0) {
      const ra = remAmt.get(e.sourceId);
      disc = ra > 0 ? r2((remDisc.get(e.sourceId) * e.amount) / ra) : 0;
      remDisc.set(e.sourceId, r2(remDisc.get(e.sourceId) - disc));
      remAmt.set(e.sourceId, r2(ra - e.amount));
    }
    // Liquor carries state VAT, not GST: the VAT inside the drinks is taken from the bill itself
    // (bar tax, included in the price), so figures stay what the bill says. Any GST on dishes
    // sold on the same bar bill stays GST.
    const bv = e.category === 'BAR' ? vats.get(`${e.sourceType}:${e.sourceId}`) : null;
    const vat = bv ? Math.min(r2(bv.vat), r2(e.amount - e.tax)) : 0;
    const gross = r2(e.amount - e.tax - vat + disc);
    const no = `${e.docNo}-${e.category.slice(0, 3)}`;
    const mode = MODE[(e.modes || [])[0]] || 'Cash';
    const id = key('s', e.sourceType, e.sourceId, e.category);
    const customer = e.party || 'Walk-in';
    add(id, 'sale', no, {
      date: e.date, time: times.get(`${e.sourceType}:${e.sourceId}`) || '', srcType: e.sourceType, srcId: e.sourceId, stream: e.category, module: HEAD[e.category] || 'Other services', channel: channels.get(e.sourceId)?.name || 'Direct', ...otaFields(e.sourceId), customer, desc: e.description || '',
      gross, discount: disc, inter: 'No', ...(sacs[e.category] ? { sac: sacs[e.category] } : {}),
      ...(e.category === 'BAR' ? { vrate: String(bv?.pct || 0), vatAmt: vat, gstAmt: r2(e.tax) } : {}),
      // GST applies to the taxable part only; drinks outside GST and the bill's round-off are not taxed.
      exempt: r2(gross - disc - (e.taxable || 0)), rate: String(e.taxable > 0 ? Math.round((e.tax / e.taxable) * 1e8) / 1e6 : 0),
    });
    const adv = e.sourceType === 'INVOICE' ? advances.get(e.sourceId) : null;
    const used = adv ? Math.min(left.get(e.sourceId), e.amount) : 0;
    if (used > 0) {
      left.set(e.sourceId, r2(left.get(e.sourceId) - used));
      // What the guest paid the platform is not an advance we hold: the platform owes it to us until it pays out.
      if (!channels.has(e.sourceId)) add(`${id}-a`, 'advadj', `ADJ-${no}`, { date: e.date, kind: adv.event ? 'Event' : 'Room booking', customer, ref: no, amount: used, link: id, auto: 1, ...bkFields(adv.m) });
    }
    const rest = r2(e.amount - used);
    if (!e.onCredit && rest > 0) {
      add(`${id}-r`, 'receipt', `RCT-${no}`, {
        date: e.date, customer, ref: no, module: HEAD[e.category] || 'Other services', amount: rest,
        mode, acct: account(mode, cfg, false), link: id, auto: 1, desc: 'Collected with bill',
      });
    }
  }

  // Voided bills: kept in the book as cancelled vouchers (struck through, outside every total, with the reason).
  for (const e of voided) {
    if (!(e.amount > 0)) continue;
    const bv = e.category === 'BAR' ? vats.get(`${e.sourceType}:${e.sourceId}`) : null;
    const vat = bv ? Math.min(r2(bv.vat), r2(e.amount - e.tax)) : 0;
    const gross = r2(e.amount - e.tax - vat);
    add(key('s', e.sourceType, e.sourceId, e.category), 'sale', `${e.docNo}-${e.category.slice(0, 3)}`, {
      date: e.date, time: times.get(`${e.sourceType}:${e.sourceId}`) || '', srcType: e.sourceType, srcId: e.sourceId, stream: e.category,
      module: HEAD[e.category] || 'Other services', channel: channels.get(e.sourceId)?.name || 'Direct', customer: e.party || 'Walk-in', desc: e.description || '',
      gross, discount: 0, inter: 'No', ...(sacs[e.category] ? { sac: sacs[e.category] } : {}),
      ...(e.category === 'BAR' ? { vrate: String(bv?.pct || 0), vatAmt: vat, gstAmt: r2(e.tax) } : {}),
      exempt: r2(gross - (e.taxable || 0)), rate: String(e.taxable > 0 ? Math.round((e.tax / e.taxable) * 1e8) / 1e6 : 0),
      status: 'cancelled', cancelReason: e.reason || 'Bill voided', cancelledAt: e.voidedAt || 0,
    });
  }

  for (const e of walk(money)) {
    if (e.status === 'CANCELLED' || e.isManual || !(e.amount > 0)) continue;
    const mode = MODE[e.mode] || 'Cash';
    const base = { date: e.date, mode, acct: account(mode, cfg, e.direction === 'OUT'), desc: e.description || e.category || '' };
    const id = key('m', e.sourceType, e.sourceId, e.date, e.amount);
    if (e.sourceType === 'OTA_PAYOUT') {
      // The platform paid for a stay it collected online: clears what it owed. Anything kept back (commission, GST on it, TCS/TDS) is the gap to what the guest paid.
      const m = advx.of('OTA_PAYOUT', e.sourceId);
      const ext = m?.ext || m?.no || '';
      add(id, 'payout', `OTP-${ext || id.slice(4, 10).toUpperCase()}`, {
        date: e.date, platform: otaName(m?.ch || 'Other OTA'), extId: ext, received: e.amount, commission: r2(Math.max(0, (m?.pre || 0) - e.amount)), tds: 0, tcs: 0, adjust: 0,
        acct: base.mode === 'Cash' ? base.acct : `Bank · ${cfg.banks[0]}`, utr: e.reference || '', auto: 1,
      });
      continue;
    }
    if (e.category === 'Advance') {
      add(id, 'advin', e.docNo || `ADR-${id.slice(4, 10).toUpperCase()}`, { ...base, kind: e.source === 'EVENT' ? 'Event' : 'Room booking', customer: e.party || 'Walk-in', bookRef: e.description || '', amount: e.amount, ...bkFields(advx.of(e.sourceType, e.sourceId)) });
    } else if (e.source === 'OTHER_INCOME') {
      add(id, 'income', `OI-${id.slice(4, 10).toUpperCase()}`, { ...base, category: 'Miscellaneous', party: e.party || e.category || '', amount: e.amount, rate: '0' });
    } else if (e.source === 'CREDIT') {
      add(id, 'receipt', `RCT-${id.slice(4, 10).toUpperCase()}`, { ...base, customer: e.party || 'Walk-in', module: 'Other services', amount: e.amount });
    } else if (e.source === 'REFUND' && (e.sourceType === 'BOOKING_REFUND' || e.sourceType === 'EVENT_REFUND')) {
      // A cancelled booking hands the advance back: it clears the advance held, it is not money the guest owes.
      add(id, 'advref', `ADF-${id.slice(4, 10).toUpperCase()}`, { ...base, kind: e.sourceType === 'EVENT_REFUND' ? 'Event' : 'Room booking', customer: e.party || 'Walk-in', amount: e.amount, ...bkFields(advx.of(e.sourceType, e.sourceId)) });
    } else if (e.source === 'REFUND') {
      add(id, 'refund', `RFD-${id.slice(4, 10).toUpperCase()}`, { ...base, customer: e.party || 'Walk-in', amount: e.amount });
    }
  }

  // What the house kept of an advance when the stay or function was cancelled: no money moves, the liability becomes income.
  for (const f of advx.forfeits) {
    if (!(f.amount > 0)) continue;
    add(key('adk', f.bk), 'advfor', `ADK-${f.no || f.bk}`, { date: f.d, kind: f.kind, customer: f.party || 'Walk-in', amount: f.amount, desc: 'Kept as cancellation charge', bk: f.bk, bkNo: f.no, auto: 1 });
  }

  // Staff: salary sheets and advances become staff vouchers (one account per employee); the app's matching expense rows are skipped so nothing is counted twice.
  const smode = (m) => MODE[m] || 'Cash';
  for (const r of staff.entries) {
    const gross = r2(Number(r.base) + Number(r.bonus));
    const payable = r2(gross - Number(r.deductions));
    const who = { staff: r.name, empId: `E${r.emp}`, desig: r.desig || '', period: r.label };
    if (payable > 0 && r.date >= '0000') {
      add(key('st', 'sal', r.id), 'salary', `SAL-${r.period.slice(0, 7)}-${r.id}`, { ...who, date: r.date, amount: payable, base: Number(r.base), bonus: Number(r.bonus), deductions: Number(r.deductions), recovered: Number(r.recovered), auto: 1 });
    }
    if (Number(r.recovered) > 0) add(key('st', 'rec', r.id), 'recovery', `ARC-${r.period.slice(0, 7)}-${r.id}`, { ...who, date: r.date, amount: Number(r.recovered), auto: 1 });
    r.pay.forEach((p, i) => add(key('st', 'pay', r.xid, i), 'spay', `SPY-${r.xid}-${i + 1}`, { ...who, date: p.d, amount: p.amount, mode: smode(p.method), acct: account(smode(p.method), cfg, true), ...(p.ref ? { ref: p.ref } : {}), auto: 1 }));
  }
  for (const a of staff.advances) {
    const who = { staff: a.name, empId: `E${a.emp}`, desig: a.desig || '' };
    const p = a.pay[0];
    add(key('st', 'adv', a.id), 'advance', `ADV-${a.id}`, { ...who, date: a.d, amount: Number(a.amount), mode: smode(p?.method || a.xmethod), acct: account(smode(p?.method || a.xmethod), cfg, true), desc: a.reason || 'Advance', auto: 1 });
    if (Number(a.sa) > 0 && a.sd && a.sk === 'REPAID') add(key('st', 'ret', a.id), 'advret', `ARP-${a.id}`, { ...who, date: a.sd, amount: Number(a.sa), mode: smode(a.sm), acct: account(smode(a.sm), cfg, false), desc: 'Repaid by staff', auto: 1 });
    if (Number(a.sa) > 0 && a.sd && a.sk === 'WRITE_OFF') add(key('st', 'off', a.id), 'advoff', `AWO-${a.id}`, { ...who, date: a.sd, amount: Number(a.sa), desc: 'Written off', auto: 1 });
  }

  for (const e of walk(expenses)) {
    if (!(e.amount > 0)) continue;
    if (staff.skip.has(Number(e.sourceId))) {
      const did = key('e', e.sourceId);
      out.dead.push(did, `${did}-p`);
      continue;
    }
    const mode = MODE[e.mode] || 'Cash';
    const vendor = e.party || 'Cash expense';
    const no = e.docNo;
    const id = key('e', e.sourceId);
    const paid = r2(e.paid);
    add(id, 'expense', no, {
      date: e.date, category: e.category, vendor, dept: 'Admin', desc: e.description || '', amount: e.amount, tax: 0, tds: 0,
      paySt: e.paymentStatus === 'PAID' ? 'Paid in full' : e.paymentStatus === 'PARTIAL' ? 'Partly paid' : 'Unpaid',
      paid, mode, acct: account(mode, cfg, true), billRef: no,
    });
    if (paid > 0) {
      add(`${id}-p`, 'vpay', `VPY-${no}`, {
        date: e.date, vendor, ref: no, amount: paid, mode, acct: account(mode, cfg, true), link: id, auto: 1, desc: 'Paid with bill',
      });
    }
  }
  return out;
}

async function importApp(lodgeId, { from, to }) {
  const pool = await getPool();
  const q = { from, to, includeCancelled: false };
  const [sales, money, expenses, cfgRow, have, advRows, barTimes, lodgeRow, slabRows, voidInv, voidBar] = await Promise.all([
    accounts.salesLedger(lodgeId, q),
    accounts.moneyLedger(lodgeId, q),
    accounts.expensesLedger(lodgeId, q),
    pool.request().input('l', sql.BigInt, lodgeId).query("SELECT data FROM dbo.ledger_docs WHERE lodge_id = @l AND kind = 'config'"),
    pool.request().input('l', sql.BigInt, lodgeId).query("SELECT doc_id, data FROM dbo.ledger_docs WHERE lodge_id = @l AND kind = 'voucher' AND doc_id LIKE 'app-%'"),
    pool.request().input('l', sql.BigInt, lodgeId).input('f', sql.Date, from).input('t', sql.Date, to)
      .query(`SELECT i.id, FORMAT(DATEADD(minute, 330, i.created_at), 'HH:mm') AS bill_time, i.bar_tax_amount, i.advance_paid, i.discount_amount, i.booking_id, i.event_booking_id, b.source, b.channel, b.external_booking_id, b.booking_number AS bno, b.pah, b.ota_commission AS ota_com,
                     CONVERT(varchar(10), b.check_in_date, 23) AS ci, CONVERT(varchar(10), b.check_out_date, 23) AS co
              FROM dbo.invoices i LEFT JOIN dbo.bookings b ON b.id = i.booking_id
              WHERE i.lodge_id = @l AND i.status = 'ISSUED'
                AND CAST(DATEADD(minute, 330, i.created_at) AS DATE) BETWEEN @f AND @t`),
    pool.request().input('l', sql.BigInt, lodgeId).input('f', sql.Date, from).input('t', sql.Date, to)
      .query("SELECT id, FORMAT(DATEADD(minute, 330, created_at), 'HH:mm') AS bill_time, tax_amount, tax_percent FROM dbo.bar_bills WHERE lodge_id = @l AND bill_date BETWEEN @f AND @t"),
    pool.request().input('l', sql.BigInt, lodgeId).query('SELECT bar_tax_percent FROM dbo.lodges WHERE id = @l'),
    pool.request().query('SELECT supply_type, MAX(sac_code) AS sac FROM dbo.gst_slabs GROUP BY supply_type'),
    pool.request().input('l', sql.BigInt, lodgeId).input('f', sql.Date, from).input('t', sql.Date, to)
      .query(`SELECT ${INVOICE_COLUMNS}, ${istDate('i.created_at')} AS bill_day, i.void_reason, i.voided_at,
                     COALESCE(b.guest_name, eb.organiser_name, i.customer_name) AS party
              FROM dbo.invoices i
              LEFT JOIN dbo.bookings b ON b.id = i.booking_id
              LEFT JOIN dbo.event_bookings eb ON eb.id = i.event_booking_id
              WHERE i.lodge_id = @l AND i.status = 'VOID' AND ${istDate('i.created_at')} BETWEEN @f AND @t`),
    pool.request().input('l', sql.BigInt, lodgeId).input('f', sql.Date, from).input('t', sql.Date, to)
      .query(`SELECT id, bill_seq, bill_date, subtotal, food_subtotal, tax_amount, food_tax_amount, total, customer_name, credit_amount, void_reason, voided_at
              FROM dbo.bar_bills WHERE lodge_id = @l AND voided_at IS NOT NULL AND bill_date BETWEEN @f AND @t`),
  ]);
  const voided = [
    ...voidInv.recordset.flatMap((r) => logic.streamEntries(r).map((e) => ({ ...e, reason: r.void_reason, voidedAt: r.voided_at ? +new Date(r.voided_at) : 0 }))),
    ...voidBar.recordset.map((r) => ({ ...logic.barBillEntry(r), reason: r.void_reason, voidedAt: r.voided_at ? +new Date(r.voided_at) : 0 })),
  ];
  // SAC code of each head's supply (from the GST slabs); liquor and other services have none.
  const SUPPLY = { ROOM: 'ACCOMMODATION', RESTAURANT: 'FOOD', EVENT: 'VENUE' };
  const sacOf = Object.fromEntries(slabRows.recordset.map((r) => [r.supply_type, r.sac]));
  const sacs = Object.fromEntries(Object.entries(SUPPLY).filter(([, t]) => sacOf[t]).map(([k, t]) => [k, sacOf[t]]));
  // VAT on drinks: bar bills store their own rate and amount; invoices use the property's bar rate.
  const barPct = Number(lodgeRow.recordset[0]?.bar_tax_percent) || 0;
  const vats = new Map([
    ...advRows.recordset.filter((a) => Number(a.bar_tax_amount) > 0).map((a) => [`INVOICE:${Number(a.id)}`, { vat: Number(a.bar_tax_amount), pct: barPct }]),
    ...barTimes.recordset.filter((b) => Number(b.tax_amount) > 0).map((b) => [`BAR_BILL:${Number(b.id)}`, { vat: Number(b.tax_amount), pct: Number(b.tax_percent) || 0 }]),
  ]);
  // The clock time each bill was issued (India time), shown under its date.
  const times = new Map([
    ...advRows.recordset.map((a) => [`INVOICE:${Number(a.id)}`, a.bill_time]),
    ...barTimes.recordset.map((b) => [`BAR_BILL:${Number(b.id)}`, b.bill_time]),
  ]);
  const walkAll = (ledger) => (ledger.days || []).flatMap((d) => d.entries);
  const advx = await advanceFacts(pool, lodgeId, from, to, walkAll(money), advRows.recordset);
  const advances = new Map(advRows.recordset.filter((a) => Number(a.advance_paid) > 0).map((a) => [Number(a.id), { adv: Number(a.advance_paid), event: a.event_booking_id != null, m: advx.inv.get(Number(a.id)) }]));
  const channels = new Map(advRows.recordset.filter((a) => a.source === 'OTA' && a.channel).map((a) => [Number(a.id), { name: otaName(a.channel), ext: a.external_booking_id || a.bno || '', pah: !!a.pah, com: Number(a.ota_com) || 0, ci: a.ci || '', co: a.co || '', nights: a.ci && a.co ? Math.max(0, Math.round((Date.parse(a.co) - Date.parse(a.ci)) / 864e5)) : 0 }]));
  const discounts = new Map(advRows.recordset.filter((a) => Number(a.discount_amount) > 0).map((a) => [Number(a.id), Number(a.discount_amount)]));
  const cfg = cfgRow.recordset[0] ? JSON.parse(cfgRow.recordset[0].data) : { counters: ['Front desk', 'Restaurant', 'Bar'], banks: ['Current account'] };
  const known = new Map(have.recordset.map((r) => [r.doc_id, JSON.parse(r.data)]));
  const same = (a, b) => JSON.stringify({ ...a, at: 0 }) === JSON.stringify({ ...b, at: 0 });
  let added = 0;
  let updated = 0;
  const staff = await staffFacts(pool, lodgeId, from, to);
  const built = buildVouchers(sales, money, expenses, cfg, advances, discounts, channels, times, vats, sacs, voided, advx, staff);
  // Auto receipts/adjustments that the current figures no longer produce (e.g. a bill
  // later covered by an advance) would double count: drop them.
  const live = new Set(built.map((v) => v.id));
  let removed = 0;
  for (const [id, old] of known) {
    if (old.auto && old.status === 'active' && !live.has(id) && old.date >= from && old.date <= to) {
      await pool.request().input('l', sql.BigInt, lodgeId).input('i', sql.NVarChar(40), id)
        .query("DELETE FROM dbo.ledger_docs WHERE lodge_id = @l AND kind = 'voucher' AND doc_id = @i");
      removed += 1;
    }
  }
  for (const id of built.dead) {
    const old = known.get(id);
    if (old && old.status === 'active') {
      await pool.request().input('l', sql.BigInt, lodgeId).input('i', sql.NVarChar(40), id)
        .query("DELETE FROM dbo.ledger_docs WHERE lodge_id = @l AND kind = 'voucher' AND doc_id = @i");
      removed += 1;
    }
  }
  for (const v of built) {
    const old = known.get(v.id);
    if (old && (old.status !== 'active' || same(old, v))) continue;
    await pool.request()
      .input('l', sql.BigInt, lodgeId).input('i', sql.NVarChar(40), v.id).input('d', sql.NVarChar(sql.MAX), JSON.stringify(v))
      .query(old
        ? "UPDATE dbo.ledger_docs SET data = @d, updated_at = SYSDATETIMEOFFSET() WHERE lodge_id = @l AND kind = 'voucher' AND doc_id = @i"
        : "INSERT INTO dbo.ledger_docs (lodge_id, kind, doc_id, data) VALUES (@l, 'voucher', @i, @d)");
    if (old) updated += 1; else added += 1;
  }
  return { added, updated: updated + removed };
}

module.exports = { importApp, buildVouchers, advanceFacts, staffFacts };
