// What each report says that is worth acting on. Plain calculations over the data
// already loaded: nothing here guesses at what the data cannot show (no dish
// "profit" without ingredient costs, no "unsold" dishes the sales list never
// mentions). Same findings as the mobile/desktop app's report_insights.dart.
import { formatPrice } from '../pages/lodge/priceFormat.js';

const warn = (title, body) => ({ tone: 'warn', title, body });
const good = (title, body) => ({ tone: 'good', title, body });
const info = (title, body) => ({ tone: 'info', title, body });

const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;
const num = (v) => Number(v) || 0;

// Whole percent of part in whole; 0 when there is no whole.
export const percentOf = (part, whole) => (whole === 0 ? 0 : Math.round((part / whole) * 100));

// Totals per name, largest first.
export function totalsBy(items, name, value) {
  const map = new Map();
  for (const item of items) map.set(name(item), (map.get(name(item)) || 0) + value(item));
  return [...map.entries()].sort((a, b) => b[1] - a[1]);
}

const day = (iso) => new Date(`${iso}T00:00:00Z`);
const isoOf = (d) => d.toISOString().slice(0, 10);

// This period against the one of the same length just before it, and the
// category that grew the most. rows is the whole history: [{ date, category, amount }].
export function comparePeriods(rows, from, to) {
  const length = Math.round((day(to) - day(from)) / 86400000) + 1;
  const priorTo = isoOf(new Date(day(from).getTime() - 86400000));
  const priorFrom = isoOf(new Date(day(from).getTime() - length * 86400000));
  let current = 0;
  let prior = 0;
  const change = new Map();
  for (const r of rows) {
    const date = String(r.date).slice(0, 10);
    if (date >= from && date <= to) {
      current += r.amount;
      change.set(r.category, (change.get(r.category) || 0) + r.amount);
    } else if (date >= priorFrom && date <= priorTo) {
      prior += r.amount;
      change.set(r.category, (change.get(r.category) || 0) - r.amount);
    }
  }
  const rises = [...change.entries()].filter(([, v]) => v > 0).sort((a, b) => b[1] - a[1]);
  return { current, prior, topRise: rises[0]?.[0] ?? null, topRiseBy: rises[0]?.[1] ?? 0 };
}

// For expenses (a rise is a warning) and other income (a rise is good).
export function trendInsights(c, { spending }) {
  const noun = spending ? 'Spending' : 'Other income';
  const list = [];
  if (c.prior > 0 && c.current !== c.prior) {
    const up = c.current > c.prior;
    const title = `${noun} ${up ? 'up' : 'down'} ${percentOf(Math.abs(c.current - c.prior), c.prior)}% on the period before`;
    const body = `${formatPrice(c.current)} against ${formatPrice(c.prior)} in the same number of days just before.`;
    list.push(up === spending ? warn(title, body) : good(title, body));
  }
  if (c.topRise != null && c.prior > 0) {
    const title = `${c.topRise} grew the most`;
    const body = `${formatPrice(c.topRiseBy)} more than in the period before.`;
    list.push(spending ? warn(title, body) : good(title, body));
  }
  return list;
}

export function bookingInsights(report, occupancy) {
  const s = report?.summary;
  if (!s) return [];
  const list = [];
  if (num(s.unbilledCount) > 0) {
    list.push(warn(`${plural(s.unbilledCount, 'stay')} not billed yet`, `Booked value ${formatPrice(s.unbilledValue)}. Bill the stays that have ended.`));
  }
  if (num(s.stayBalanceDue) > 0) {
    list.push(warn(`${formatPrice(s.stayBalanceDue)} still due on these stays`, 'Collect it, or record it as credit.'));
  }
  if (num(s.stayCreditOutstanding) > 0) {
    list.push(info(`${formatPrice(s.stayCreditOutstanding)} of room credit is unpaid`, 'Follow up under Credit accounts.'));
  }
  const cancelled = num(s.byStatus?.CANCELLED);
  if (cancelled > 0) {
    const share = percentOf(cancelled, num(s.totalBookings));
    const body = `${plural(cancelled, 'cancellation')} out of ${plural(num(s.totalBookings), 'booking')}.`;
    list.push(share >= 20 ? warn(`${share}% of bookings were cancelled`, body) : info(`${share}% of bookings were cancelled`, body));
  }
  const days = occupancy?.days || [];
  if (days.length > 1 && num(occupancy?.totalRooms) > 0) {
    const sorted = [...days].sort((a, b) => a.occupancyPercent - b.occupancyPercent);
    const lo = sorted[0];
    const hi = sorted[sorted.length - 1];
    if (lo.occupancyPercent !== hi.occupancyPercent) {
      list.push(info(`Fullest day ${shortDay(hi.date)}, quietest ${shortDay(lo.date)}`, `${hi.occupancyPercent}% against ${lo.occupancyPercent}% occupancy.`));
    }
  }
  return list;
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
function shortDay(iso) {
  const [y, m, d] = String(iso).slice(0, 10).split('-').map(Number);
  return `${d} ${MONTHS[m - 1]} ${y}`;
}

// Room money billed by category, from the stays listed.
export const billedByCategory = (report) =>
  totalsBy(
    (report?.bookings || []).filter((b) => b.status !== 'CANCELLED' && b.billedAmount != null),
    (b) => b.categoryName || 'Other',
    (b) => num(b.billedAmount)
  );

// Functions that count as business: not drafts, not cancelled.
export const liveEvents = (report) => (report?.events || []).filter((e) => e.status !== 'DRAFT' && e.status !== 'CANCELLED');

export function eventInsights(report) {
  if (!report) return [];
  const list = [];
  const unbilled = liveEvents(report).filter((e) => e.invoiceNumber == null);
  if (unbilled.length > 0) {
    list.push(warn(`${plural(unbilled.length, 'function')} not billed yet`, `Worth ${formatPrice(unbilled.reduce((t, e) => t + num(e.totalAmount), 0))}.`));
  }
  const due = num(report.summary?.totals?.balanceDue);
  if (due > 0) {
    list.push(warn(`${formatPrice(due)} still to be paid on functions`, 'Includes unpaid credit and the balance on unbilled functions.'));
  }
  const drafts = (report.events || []).filter((e) => e.status === 'DRAFT').length;
  if (drafts > 0) list.push(info(`${plural(drafts, 'draft')} waiting to be confirmed`, 'Drafts are not counted in any total.'));
  const cancelled = num(report.summary?.cancelled?.count);
  if (cancelled > 0) list.push(info(`${plural(cancelled, 'function')} cancelled`, 'Check the reasons in the details.'));
  return list;
}

// Best and weakest sellers by quantity, among the items that sold.
export function sellers(items, count = 5) {
  const sorted = [...items].sort((a, b) => (b.quantity !== a.quantity ? b.quantity - a.quantity : b.amount - a.amount));
  const top = sorted.slice(0, count);
  // With only a handful of items the two lists would just repeat each other.
  const bottom = sorted.length < count * 2 ? [] : [...sorted].reverse().slice(0, count);
  return { top, bottom };
}

const pad2 = (n) => String(n).padStart(2, '0');

export function foodInsights(report, hours = []) {
  const s = report?.summary;
  if (!s) return [];
  const list = [];
  if (num(s.unbilledDeliveredValue) > 0) {
    list.push(warn(`${formatPrice(s.unbilledDeliveredValue)} delivered but not billed`, 'Bill these orders.'));
  }
  if (num(s.cancelledCount) > 0) {
    const share = percentOf(num(s.cancelledCount), num(s.totalOrders));
    const body = `${plural(s.cancelledCount, 'order')} of ${s.totalOrders}. Check the reasons in the export.`;
    list.push(share >= 10 ? warn(`${share}% of orders were cancelled`, body) : info(`${share}% of orders were cancelled`, body));
  }
  const busiest = [...hours].sort((a, b) => b.orderCount - a.orderCount)[0];
  if (busiest && busiest.orderCount > 0) {
    const h = busiest.hour;
    list.push(info(`Busiest hour: ${pad2(h)}:00 to ${pad2((h + 1) % 24)}:00`, `${plural(busiest.orderCount, 'order')} placed in that hour. Plan kitchen staff around it.`));
  }
  return list;
}

export function serviceInsights(report) {
  if (!report) return [];
  const list = [];
  if (num(report.totals?.unbilledValue) > 0) {
    list.push(warn(`${formatPrice(report.totals.unbilledValue)} completed but not billed`, 'Bill these uses.'));
  }
  const total = (report.byService || []).reduce((t, r) => t + num(r.value), 0);
  if ((report.byService || []).length > 0 && total > 0) {
    const best = [...report.byService].sort((a, b) => b.value - a.value)[0];
    list.push(info(`${best.serviceName} earns the most`, `${percentOf(best.value, total)}% of service value, ${plural(best.uses, 'use')}.`));
  }
  return list;
}

export function laundryInsights(report) {
  if (!report) return [];
  const list = [];
  const linen = report.linen?.totals || {};
  const lostOrDamaged = num(linen.lost) + num(linen.damaged);
  if (lostOrDamaged > 0) {
    list.push(warn(`${plural(lostOrDamaged, 'linen piece')} lost or damaged`, `${num(linen.lost)} lost, ${num(linen.damaged)} damaged in this period.`));
  }
  for (const w of (report.linen?.byWasher || []).filter((x) => num(x.notBack) > 0)) {
    list.push(warn(`${plural(w.notBack, 'piece')} not back from ${w.washedBy ? w.washedBy : 'an unnamed washer'}`, 'Follow up before the next batch.'));
  }
  const guest = report.guest?.totals || {};
  if (num(guest.open) > 0) list.push(info(`${plural(guest.open, 'guest order')} still open`, `Worth ${formatPrice(guest.openValue)}.`));
  if (num(guest.handedOver) > 0 && num(guest.profit) < 0) {
    list.push(warn('Guest laundry is losing money', 'Washing costs exceed what guests were charged.'));
  }
  return list;
}

export function profitInsights(r) {
  if (!r) return [];
  const list = [];
  const totalExpenses = num(r.expenses?.totalExpenses);
  if (num(r.sales) <= 0 && totalExpenses <= 0) return list;
  if (num(r.netProfit) < 0) {
    list.push(warn(`A loss of ${formatPrice(Math.abs(r.netProfit))} in this period`, `Sales ${formatPrice(r.sales)}, expenses ${formatPrice(totalExpenses)}.`));
  } else if (num(r.sales) > 0) {
    list.push(good(`${percentOf(r.netProfit, r.sales)}% net margin`, `${formatPrice(r.netProfit)} net profit on ${formatPrice(r.sales)} of sales.`));
  }
  const byCategory = r.expenses?.byCategory || [];
  if (byCategory.length > 0 && totalExpenses > 0) {
    const biggest = [...byCategory].sort((a, b) => b.amount - a.amount)[0];
    list.push(info(`${biggest.categoryName} is the biggest cost`, `${formatPrice(biggest.amount)}, ${percentOf(biggest.amount, totalExpenses)}% of expenses.`));
  }
  const skipped = r.depreciation?.skipped || [];
  if (skipped.length > 0) {
    list.push(warn(`${plural(skipped.length, 'asset')} left out of depreciation`, 'Profit is overstated until their cost, date and rate are filled in.'));
  }
  return list;
}
