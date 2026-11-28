// The arithmetic and the payload for putting (part of) a bill on credit, kept out of the component the
// way paymentSplit.js is. One shape is used by every billing screen: Rooms, Restaurant, Events, Services
// and the Bar.

const round2 = (n) => Math.round(n * 100) / 100;

export const emptyNewParty = () => ({ name: '', phone: '', defaultCreditDays: '' });

export const emptyCredit = () => ({
  on: false,
  amount: '',
  // 'pick' = an existing customer chosen from search, 'new' = a customer typed in
  partyMode: 'pick',
  party: null, // {id, name, phone, outstanding}
  newParty: emptyNewParty(),
  dueDate: '',
});

// What is actually going on credit: never more than is due, never negative, and nothing when off.
export function creditAmountOf(credit, due) {
  if (!credit?.on) return 0;
  const n = Number(credit.amount);
  if (!Number.isFinite(n) || n <= 0) return 0;
  return round2(Math.min(n, Math.max(0, due)));
}

const TEN_DIGITS = /^\d{10}$/;
const digits = (s) => String(s ?? '').replace(/\D/g, '').slice(-10);

// A message for the first thing wrong, or null. Mirrors the server's rules so the desk is told early.
export function creditError(credit, due) {
  if (!credit?.on) return null;
  const n = Number(credit.amount);
  if (!(n > 0)) return 'Enter the amount to put on credit.';
  if (n > due + 0.005) return `Credit can’t be more than the amount due (₹${due}).`;
  if (credit.partyMode === 'pick') return credit.party ? null : 'Choose who the credit is for, or add a new customer.';
  const p = credit.newParty;
  if (!p.name.trim()) return 'Enter the customer’s name.';
  if (!TEN_DIGITS.test(digits(p.phone))) return 'Enter a 10-digit phone number.';
  return null;
}

// The `credit` object the billing endpoints accept.
export function toCreditPayload(credit, amount) {
  const payload = { amount };
  if (credit.dueDate) payload.dueDate = credit.dueDate;
  if (credit.partyMode === 'pick') {
    payload.partyId = credit.party.id;
  } else {
    const p = credit.newParty;
    payload.party = { name: p.name.trim(), phone: digits(p.phone), defaultCreditDays: Number(p.defaultCreditDays) || 0 };
  }
  return payload;
}

// The name to print for whoever the credit is owed by.
export const creditPartyName = (credit) =>
  credit?.partyMode === 'pick' ? credit.party?.name ?? '' : credit?.newParty?.name?.trim() ?? '';
