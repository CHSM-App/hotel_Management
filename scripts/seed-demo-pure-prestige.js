// Demo data for "Pure Prestige Suites" (lodge 10): ~3 months of bookings (direct + OTA),
// AI ID scans, restaurant orders, invoices, expenses, feedback, housekeeping.
//
//   node scripts/seed-demo-pure-prestige.js --dry    read-only: build everything in memory, print a summary
//   node scripts/seed-demo-pure-prestige.js --run    write it (records baseline ids first)
//   node scripts/seed-demo-pure-prestige.js --undo   delete everything the --run added (by baseline ids)
//
// Writes only lodge 10 rows. Existing rows are never edited, except lodge_settings (AI credits,
// channel_manager flag) and the number counters, which only move forward.
require('dotenv').config();
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const sharp = require('sharp');
const { getPool } = require('../src/config/connection');

const LODGE = 10;
const TODAY = '2026-12-17';
const FIRST_DAY = '2026-09-17';
const LAST_DAY = '2027-01-06';
const NOW_MIN = 19 * 60 + 30; // nothing is stamped later than 19:30 IST today
const BASELINE = path.join(__dirname, '_demo-baseline.json');
const ID_DIR = path.join(__dirname, '..', 'uploads', 'id-proofs');
const USERS = { owner: 19, kitchen: 20, captain: 21, accountant: 22, reception: 23 };

// ---------- helpers ----------
let seed = 20261217;
const rnd = () => { seed |= 0; seed = (seed + 0x6d2b79f5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
const ri = (a, b) => a + Math.floor(rnd() * (b - a + 1));
const pick = (arr) => arr[Math.floor(rnd() * arr.length)];
const wpick = (pairs) => { const tot = pairs.reduce((s, p) => s + p[1], 0); let r = rnd() * tot; for (const [v, w] of pairs) { if ((r -= w) < 0) return v; } return pairs[0][0]; };
const r2 = (n) => Math.round((n + Number.EPSILON) * 100) / 100;
const digits = (n) => Array.from({ length: n }, () => ri(0, 9)).join('');
const token = () => crypto.randomBytes(18).toString('base64url');
const addDays = (iso, n) => { const d = new Date(`${iso}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); };
const diffDays = (a, b) => Math.round((new Date(`${b}T00:00:00Z`) - new Date(`${a}T00:00:00Z`)) / 86400000);
const dow = (iso) => new Date(`${iso}T00:00:00Z`).getUTCDay(); // 0 Sun
const hhmm = (m) => `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}:00`;
const at = (iso, min) => `${iso}T${hhmm(Math.min(min, 23 * 60 + 59))}+05:30`; // IST wall clock
const clampToday = (iso, min) => (iso === TODAY ? Math.min(min, NOW_MIN) : min);
const inr = (n) => Number(n).toLocaleString('en-IN');
const tax = (gross, rate) => { const half = r2((gross * rate) / (100 + rate) / 2); return { cgst: half, sgst: half }; };

class Raw { constructor(s) { this.s = s; } }
const raw = (s) => new Raw(s);
const q = (v) => {
  if (v === null || v === undefined) return 'NULL';
  if (v instanceof Raw) return v.s;
  if (typeof v === 'boolean') return v ? '1' : '0';
  if (typeof v === 'number') return String(v);
  return `N'${String(v).replace(/'/g, "''")}'`;
};
const ins = (table, o) => {
  const keys = Object.keys(o);
  return `INSERT INTO dbo.${table} (${keys.join(',')}) VALUES (${keys.map((k) => q(o[k])).join(',')});`;
};

// ---------- people & places ----------
const FIRST_M = ['Rahul', 'Amit', 'Sanjay', 'Vikram', 'Rohan', 'Prasad', 'Nilesh', 'Suresh', 'Ajay', 'Mahesh', 'Sachin', 'Omkar', 'Tushar', 'Yogesh', 'Deepak', 'Kiran', 'Manoj', 'Pratik', 'Siddharth', 'Akash', 'Nitin', 'Vivek', 'Rajesh', 'Harish', 'Sagar', 'Ganesh', 'Vinayak', 'Abhijit', 'Rakesh', 'Anand'];
const FIRST_F = ['Priya', 'Sneha', 'Pooja', 'Neha', 'Anita', 'Swati', 'Kavita', 'Rutuja', 'Shweta', 'Meera', 'Divya', 'Sayali', 'Manasi', 'Aarti', 'Rashmi', 'Vaishali', 'Komal', 'Smita', 'Namrata', 'Pallavi'];
const LAST = ['Patil', 'Sawant', 'Desai', 'Naik', 'Kamat', 'Parab', 'Gawade', 'Shinde', 'Joshi', 'Kulkarni', 'Deshpande', 'Bhosale', 'More', 'Jadhav', 'Pawar', 'Gaikwad', 'Shetty', 'Nair', 'Reddy', 'Iyer', 'Mehta', 'Shah', 'Gupta', 'Verma', 'Singh', 'Fernandes', 'D\'Souza', 'Rane', 'Dalvi', 'Samant', 'Prabhu', 'Kudalkar'];
const CITIES = [['Pune', 'Maharashtra'], ['Mumbai', 'Maharashtra'], ['Kolhapur', 'Maharashtra'], ['Belagavi', 'Karnataka'], ['Bengaluru', 'Karnataka'], ['Hyderabad', 'Telangana'], ['Panaji', 'Goa'], ['Margao', 'Goa'], ['Thane', 'Maharashtra'], ['Nashik', 'Maharashtra'], ['Ahmedabad', 'Gujarat'], ['Sangli', 'Maharashtra'], ['Sawantwadi', 'Maharashtra'], ['Kudal', 'Maharashtra'], ['Ratnagiri', 'Maharashtra']];
const REQUESTS = ['Late check-in expected after 9 PM', 'Need an extra bed for a child', 'Ground floor room preferred', 'Travelling with an elderly person, please keep a low floor', 'Early check-in if possible', 'Quiet room away from the road', 'Celebrating anniversary, a small surprise would be nice', 'Vegetarian meals only'];
const CHANNELS = [['booking.com', 38], ['makemytrip', 28], ['goibibo', 14], ['agoda', 12], ['expedia', 8]];
const extId = (ch) => ({ 'booking.com': () => digits(10), makemytrip: () => `NH${digits(13)}`, goibibo: () => `GO${digits(11)}`, agoda: () => digits(9), expedia: () => digits(10) })[ch]();

const usedPhones = new Set();
const phone = () => { let p; do { p = `${pick(['9', '9', '8', '7'])}${digits(9)}`; } while (usedPhones.has(p)); usedPhones.add(p); return p; };

function idProof() {
  const type = wpick([['AADHAAR', 70], ['DRIVING_LICENSE', 12], ['VOTER_ID', 6], ['PAN', 4], ['PASSPORT', 3], ['OTHER', 5]]);
  const number = { AADHAAR: () => digits(12), DRIVING_LICENSE: () => `MH${digits(2)} ${2010 + ri(0, 14)}${digits(7)}`, VOTER_ID: () => `${pick(['XYZ', 'MHB', 'KNT', 'GOA'])}${digits(7)}`, PAN: () => `${pick(['ABCPS', 'BKMPN', 'CQRPD', 'DFGPJ'])}${digits(4)}${pick(['A', 'K', 'M', 'R'])}`, PASSPORT: () => `${pick(['K', 'L', 'M', 'P'])}${digits(7)}`, OTHER: () => `ID${digits(8)}` }[type]();
  return { type, number };
}

// ---------- menu ----------
const MENU = [
  ['Breakfast', 1, [['Poha', 80, 'VEG'], ['Misal Pav', 110, 'VEG'], ['Masala Dosa', 120, 'VEG'], ['Aloo Paratha (2 pcs)', 110, 'VEG'], ['Omelette & Toast', 90, 'NON_VEG'], ['Idli Sambar', 90, 'VEG']]],
  ['Soups', 3, [['Tomato Soup', 90, 'VEG'], ['Sweet Corn Chicken Soup', 120, 'NON_VEG'], ['Solkadhi', 50, 'VEG']]],
  ['Main Course – Veg', 5, [['Paneer Butter Masala', 220, 'VEG'], ['Dal Tadka', 150, 'VEG'], ['Veg Kolhapuri', 190, 'VEG'], ['Mix Veg', 170, 'VEG'], ['Dal Khichdi', 160, 'VEG']]],
  ['Main Course – Non-Veg', 6, [['Malvani Chicken Curry', 260, 'NON_VEG'], ['Chicken Masala', 250, 'NON_VEG'], ['Egg Curry', 170, 'NON_VEG'], ['Fish Curry Rice Thali', 300, 'NON_VEG'], ['Prawns Masala', 340, 'NON_VEG']]],
  ['Seafood Specials', 7, [['Surmai Fry', 380, 'NON_VEG'], ['Bangda Fry', 220, 'NON_VEG'], ['Pomfret Tawa Fry', 420, 'NON_VEG'], ['Tisrya Masala', 280, 'NON_VEG']]],
  ['Breads', 8, [['Butter Roti', 25, 'VEG'], ['Tandoori Roti', 20, 'VEG'], ['Butter Naan', 50, 'VEG'], ['Bhakri', 30, 'VEG']]],
  ['Beverages', 9, [['Masala Chai', 25, 'VEG'], ['Filter Coffee', 40, 'VEG'], ['Fresh Lime Soda', 60, 'VEG'], ['Kokum Sherbet', 60, 'VEG'], ['Cold Coffee', 90, 'VEG'], ['Mineral Water', 20, 'VEG']]],
  ['Desserts', 10, [['Modak (2 pcs)', 80, 'VEG'], ['Gulab Jamun (2 pcs)', 70, 'VEG'], ['Ice Cream Scoop', 60, 'VEG']]],
];
const PORTIONED = { 'Paneer Butter Masala': [['Half Plate', 150], ['Full Plate', 220]], 'Chicken Masala': [['Half Plate', 170], ['Full Plate', 250]], 'Malvani Chicken Curry': [['Half Plate', 180], ['Full Plate', 260]], 'Prawns Masala': [['Half Plate', 240], ['Full Plate', 340]] };

// ---------- DB reads ----------
async function loadContext(pool) {
  const one = async (s) => (await pool.request().query(s)).recordset;
  const rooms = await one(`SELECT r.id, r.room_number, c.id cat_id, c.name cat, c.base_price FROM dbo.rooms r JOIN dbo.room_categories c ON c.id=r.category_id WHERE r.lodge_id=${LODGE} AND r.is_active=1 ORDER BY r.id`);
  const busy = await one(`SELECT br.room_id, CONVERT(varchar(10),br.check_in_date,23) ci, CONVERT(varchar(10),br.check_out_date,23) co FROM dbo.booking_rooms br JOIN dbo.bookings b ON b.id=br.booking_id WHERE b.lodge_id=${LODGE} AND b.status<>'CANCELLED'`);
  const series = Object.fromEntries((await one(`SELECT series_type, next_number FROM dbo.invoice_series WHERE lodge_id=${LODGE}`)).map((r) => [r.series_type, Number(r.next_number)]));
  const bseq = Object.fromEntries((await one(`SELECT CONVERT(varchar(7),seq_date,23) m, next_number FROM dbo.booking_sequences WHERE lodge_id=${LODGE}`)).map((r) => [r.m, Number(r.next_number)]));
  const fcount = Object.fromEntries((await one(`SELECT CONVERT(varchar(10),order_date,23) d, next_number FROM dbo.food_order_counters WHERE lodge_id=${LODGE}`)).map((r) => [r.d, Number(r.next_number)]));
  const eseq = Object.fromEntries((await one(`SELECT CONVERT(varchar(7),seq_date,23) m, next_number FROM dbo.event_sequences WHERE lodge_id=${LODGE}`)).map((r) => [r.m, Number(r.next_number)]));
  const phones = (await one(`SELECT phone FROM dbo.customers WHERE lodge_id=${LODGE}`)).map((r) => r.phone);
  phones.forEach((p) => usedPhones.add(p));
  const maxes = {};
  for (const t of ['customers', 'bookings', 'booking_rooms', 'booking_guests', 'booking_vehicles', 'advance_receipts', 'invoices', 'payment_lines', 'food_orders', 'food_order_items', 'menu_categories', 'menu_items', 'menu_item_portions', 'dining_tables', 'ai_scan_log', 'expenses', 'expense_payments', 'expense_categories', 'vendors', 'feedback_requests', 'housekeeping_log', 'channel_events', 'channel_room_maps', 'bar_orders', 'bar_order_items', 'bar_bills', 'bar_bill_payments', 'bar_products', 'bar_menu_items', 'bar_categories', 'bar_stock_movements', 'laundry_orders', 'laundry_order_items', 'service_usages', 'lodge_services', 'event_bookings', 'event_booking_addons', 'income_categories', 'income_entries', 'income_receipts']) {
    maxes[t] = Number((await one(`SELECT ISNULL(MAX(id),0) m FROM dbo.${t}`))[0].m);
  }
  const settings = (await one(`SELECT ai_scan_credits, channel_manager FROM dbo.lodge_settings WHERE lodge_id=${LODGE}`))[0];
  const hasConn = (await one(`SELECT 1 x FROM dbo.channel_connections WHERE lodge_id=${LODGE}`)).length > 0;
  const existingHk = (await one(`SELECT room_id FROM dbo.housekeeping_rooms WHERE lodge_id=${LODGE}`)).map((r) => Number(r.room_id));
  return { eseq, rooms, busy, series, bseq, fcount, maxes, settings, hasConn, existingHk };
}

// ---------- generation ----------
function occupancyTarget(d) {
  let p = d < '2026-10-01' ? 0.36 : d < '2026-10-16' ? 0.46 : d < '2026-11-01' ? 0.52 : d < '2026-11-16' ? 0.76 : d < '2026-12-01' ? 0.6 : d < '2026-12-16' ? 0.68 : d < '2026-12-23' ? 0.66 : d <= '2027-01-02' ? 0.94 : 0.5;
  if (d >= '2026-10-18' && d <= '2026-10-22') p = Math.max(p, 0.7); // Dasara
  if ([5, 6].includes(dow(d))) p = Math.min(0.95, p + 0.14);
  if (d > TODAY) { const ahead = diffDays(TODAY, d); p *= ahead <= 5 ? 0.85 : ahead <= 14 ? 0.6 : d <= '2027-01-02' ? 0.72 : 0.2; }
  // Demo scale: keep the calendar light — a few bookings a week, a few more around today and New Year.
  p *= d >= '2026-12-13' && d <= '2026-12-19' ? 1.1 : d >= '2026-12-24' && d <= '2027-01-02' ? 0.38 : 0.16;
  return Math.min(p, 0.96);
}
function rateFor(room, d) {
  let m = 1;
  if ([5, 6].includes(dow(d))) m += 0.15;
  if (d >= '2026-11-06' && d <= '2026-11-12') m += 0.3;
  if (d >= '2026-10-18' && d <= '2026-10-22') m += 0.12;
  if (d >= '2026-12-24' && d <= '2027-01-01') m += 0.4;
  return Math.round((Number(room.base_price) * m) / 50) * 50;
}

function genBookings(ctx) {
  const busy = new Map(ctx.rooms.map((r) => [r.id, new Set()]));
  for (const b of ctx.busy) for (let d = b.ci; d < b.co; d = addDays(d, 1)) busy.get(String(b.room_id))?.add(d);
  const freeRun = (roomId, ci, n) => { let k = 0; while (k < n && !busy.get(roomId).has(addDays(ci, k)) && addDays(ci, k) <= LAST_DAY) k++; return k; };
  const take = (roomId, ci, n) => { for (let k = 0; k < n; k++) busy.get(roomId).add(addDays(ci, k)); };

  const stays = [];
  for (let d = FIRST_DAY; d <= LAST_DAY; d = addDays(d, 1)) {
    const p = occupancyTarget(d);
    const startProb = p / (2.1 - 2.1 * p + p);
    for (const room of ctx.rooms) {
      if (busy.get(room.id).has(d) || rnd() > startProb) continue;
      const want = wpick([[1, 34], [2, 34], [3, 18], [4, 9], [5, 5]]);
      const n = freeRun(room.id, d, want);
      if (!n) continue;
      take(room.id, d, n);
      const rooms = [room];
      if (rnd() < 0.09) { // family / group: a second room, same dates
        const other = ctx.rooms.find((r) => r.id !== room.id && freeRun(r.id, d, n) === n && rnd() < 0.35);
        if (other) { take(other.id, d, n); rooms.push(other); }
      }
      stays.push({ ci: d, co: addDays(d, n), rooms, n });
    }
  }
  return stays;
}

// A few cancelled stays that never held a room (they don't use `busy`).
function genCancelled(ctx, count) {
  const out = [];
  for (let i = 0; i < count; i++) {
    const ci = addDays(FIRST_DAY, ri(0, diffDays(FIRST_DAY, '2026-12-28')));
    const n = ri(1, 3);
    out.push({ ci, co: addDays(ci, n), rooms: [pick(ctx.rooms)], n, cancelled: true });
  }
  return out;
}

function buildGuests(booking, rooms) {
  const female = rnd() < 0.3;
  const first = pick(female ? FIRST_F : FIRST_M);
  const last = pick(LAST);
  const [city, state] = pick(CITIES);
  const adults = Math.min(rooms.length * 2, wpick([[1, 22], [2, 48], [3, 16], [4, 14]]));
  const children = rnd() < 0.25 ? ri(1, 2) : 0;
  const companions = [];
  for (let i = 1; i < adults; i++) companions.push({ name: `${pick([...FIRST_M, ...FIRST_F])} ${rnd() < 0.8 ? last : pick(LAST)}`, child: false });
  for (let i = 0; i < children; i++) companions.push({ name: `${pick(['Aarav', 'Ishaan', 'Anaya', 'Myra', 'Vihaan', 'Siya', 'Reyansh'])} ${last}`, child: true });
  return { name: `${first} ${last}`, adults, children, companions, city, state, female };
}

function buildAll(ctx) {
  const stays = [...genBookings(ctx), ...genCancelled(ctx, 6)];
  stays.sort((a, b) => (a.ci < b.ci ? -1 : a.ci > b.ci ? 1 : 0));

  // Customer pool: ~22% of bookings are repeat guests.
  const customers = [];
  const bookings = [];
  for (const s of stays) {
    const arrived = !s.cancelled && s.ci <= TODAY;
    const out = !s.cancelled && s.co <= TODAY;
    const status = s.cancelled ? 'CANCELLED' : out ? 'CHECKED_OUT' : arrived ? 'CHECKED_IN' : 'BOOKED';
    const ota = rnd() < 0.42;
    const channel = ota ? wpick(CHANNELS) : null;
    const walkIn = !ota && !s.cancelled && rnd() < 0.3 && s.ci <= TODAY;
    const lead = walkIn ? 0 : ota ? ri(1, 25) : ri(1, 20);
    let createdDate = walkIn ? s.ci : addDays(s.ci, -lead);
    if (createdDate < '2026-09-01') createdDate = '2026-09-01';
    if (createdDate > TODAY) createdDate = TODAY;
    const createdMin = clampToday(createdDate, walkIn ? ri(11 * 60, 19 * 60) : ri(8 * 60, 22 * 60));

    let cust;
    if (customers.length && rnd() < 0.22) cust = pick(customers);
    else { cust = { ...buildGuests(null, s.rooms), phone: ota && rnd() < 0.35 ? '' : phone(), id: null, stays: 0, spend: 0, last: null, firstCreated: createdDate, dob: rnd() < 0.3 ? `${ri(1972, 2000)}-${String(ri(1, 12)).padStart(2, '0')}-${String(ri(1, 28)).padStart(2, '0')}` : null, optIn: rnd() < 0.45, proof: idProof() }; customers.push(cust); }
    const g = { ...buildGuests(null, s.rooms), name: cust.name, city: cust.city, state: cust.state };
    g.adults = Math.min(s.rooms.length * 2, g.adults); // keep headcount valid for the rooms
    g.companions.forEach((c) => { if (rnd() < 0.8) c.name = `${c.name.split(' ')[0]} ${cust.name.split(' ').slice(1).join(' ')}`; });
    // nights & prices per room
    const nightsPerRoom = s.rooms.map((room) => Array.from({ length: s.n }, (_, k) => {
      const d = addDays(s.ci, k);
      const base = rateFor(room, d);
      return { date: d, amount: ota ? Math.round((base * (0.94 + rnd() * 0.16)) / 50) * 50 : base };
    }));
    const total = nightsPerRoom.flat().reduce((t, x) => t + x.amount, 0);

    bookings.push({ s, status, ota, channel, walkIn, createdDate, createdMin, cust, g, nightsPerRoom, total, foods: [], vehicle: rnd() < 0.3 });
  }
  return { bookings, customers };
}

function decorateBookings(ctx, bookings) {
  const hk = [];
  for (const b of bookings) {
    const { s } = b;
    // ---- payment plan ----
    if (b.ota) {
      b.pah = rnd() < 0.3;
      b.otaPrepaid = b.pah || b.status === 'CANCELLED' ? null : b.total;
      b.commissionPct = pick([14, 15, 16, 17, 18]);
      b.ota_commission = r2((b.total * b.commissionPct) / 100);
      b.meal = wpick([['EP', 60], ['CP', 40]]);
      b.ext = extId(b.channel);
      b.bookedOn = `${b.createdDate} ${hhmm(b.createdMin)}`;
      b.request = rnd() < 0.3 ? pick(REQUESTS) : null;
      b.advance = 0;
    } else if (b.status !== 'CANCELLED') {
      const full = b.walkIn && rnd() < 0.55;
      b.advance = full ? b.total : rnd() < 0.8 ? Math.min(b.total, pick([500, 1000, 1000, 1500, 2000])) : 0;
      b.advMethod = wpick([['UPI', 55], ['CASH', 30], ['CARD', 15]]);
      b.advRef = b.advMethod === 'CASH' ? null : digits(12);
    } else b.advance = 0;

    // ---- stay times ----
    if (b.status === 'CHECKED_IN' || b.status === 'CHECKED_OUT') {
      b.inMin = clampToday(s.ci, ri(11 * 60 + 5, 20 * 60));
      if (b.walkIn) b.createdMin = Math.max(8 * 60, b.inMin - ri(5, 25));
      b.outMin = s.co === TODAY ? ri(8 * 60, 11 * 60 + 20) : ri(7 * 60 + 30, 11 * 60 + 30);
    }
    // ---- who was scanned by AI ----
    b.scanned = (b.status === 'CHECKED_IN' || b.status === 'CHECKED_OUT') && rnd() < 0.66;
    b.hasId = b.scanned || ((b.status === 'CHECKED_IN' || b.status === 'CHECKED_OUT') && rnd() < 0.85);
    b.docs = [];
    if (b.scanned) b.docs = Array.from({ length: b.g.adults }, () => `${crypto.randomUUID()}.png`);
  }
}

// ---------- restaurant ----------
function pickItems(menu, kind) {
  const n = kind === 'COUNTER' ? ri(1, 3) : kind === 'ROOM' ? ri(1, 4) : ri(2, 6);
  const lines = [];
  const used = new Set();
  for (let i = 0; i < n; i++) {
    const it = pick(menu);
    if (used.has(it.name)) continue;
    used.add(it.name);
    let price = it.price, label = null, name = it.name;
    if (PORTIONED[it.name] && rnd() < 0.6) { const [pl, pp] = pick(PORTIONED[it.name]); label = pl; price = pp; name = `${it.name} (${pl})`; }
    const qty = it.price <= 60 ? ri(1, 3) : wpick([[1, 60], [2, 30], [3, 10]]);
    lines.push({ it, name, label, price, qty, line: price * qty });
  }
  return lines;
}
const foodTotal = (lines) => lines.reduce((t, l) => t + l.line, 0);
const mealSlot = (kind) => (kind === 'ROOM' ? wpick([[8 * 60 + 30, 2], [13 * 60 + 15, 2], [16 * 60, 1], [20 * 60 + 30, 5]]) : wpick([[9 * 60, 1], [13 * 60, 4], [16 * 60 + 30, 2], [20 * 60, 6]]));

function genRoomFood(bookings, menu) {
  const orders = [];
  for (const b of bookings) {
    if (b.status !== 'CHECKED_IN' && b.status !== 'CHECKED_OUT') continue;
    if (b.status !== 'CHECKED_IN' && rnd() > 0.5) continue;
    const count = b.status === 'CHECKED_IN' ? ri(2, 3) : ri(1, Math.min(3, b.s.n + 1));
    for (let i = 0; i < count; i++) {
      const dayIdx = ri(0, b.s.n - 1);
      let date = addDays(b.s.ci, dayIdx);
      let min = mealSlot('ROOM') + ri(0, 40);
      if (date === b.s.ci) min = Math.max(min, b.inMin + 40);
      if (date === b.s.co) continue;
      if (date === TODAY) min = Math.min(min, NOW_MIN - 20);
      if (date > TODAY) continue;
      const lines = pickItems(menu, 'ROOM');
      if (!lines.length) continue;
      const room = pick(b.s.rooms);
      orders.push({ source: 'ROOM', date, min, lines, roomId: room.id, booking: b, guest: b.g.name, phone: b.cust.phone || null, onRoomBill: true, cancelled: rnd() < 0.04 });
    }
  }
  return orders;
}

function genRestaurant(menu, tables) {
  const orders = [];
  for (let d = FIRST_DAY; d <= TODAY; d = addDays(d, 1)) {
    const base = d < '2026-10-01' ? 3 : d < '2026-11-01' ? 6 : d < '2026-11-16' ? 11 : 8;
    const weekend = [5, 6, 0].includes(dow(d)) ? 1.5 : 1;
    const n = Math.max(0, Math.round(base * weekend * 0.3 + ri(-1, 1)));
    for (let i = 0; i < n; i++) {
      const kind = rnd() < 0.82 ? 'TABLE' : 'COUNTER';
      let min = mealSlot('TABLE') + ri(-20, 60);
      if (d === TODAY) min = Math.min(min, NOW_MIN - 15 - ri(0, 200));
      const lines = pickItems(menu, kind);
      if (!lines.length) continue;
      const parcel = kind === 'COUNTER';
      orders.push({ source: kind, date: d, min, lines, table: kind === 'TABLE' ? pick(tables) : null, guest: parcel && rnd() < 0.6 ? `${pick([...FIRST_M, ...FIRST_F])} ${pick(LAST)}` : null, phone: parcel && rnd() < 0.5 ? phone() : null, parcel, cancelled: rnd() < 0.03 });
    }
  }
  return orders;
}

// ---------- bar / laundry / services / events / income ----------
const BAR = [
  ['Whisky', 'Royal Stag', 750, [['30 ml', 30, 90], ['60 ml', 60, 170], ['180 ml', 180, 480]]],
  ['Whisky', 'Blenders Pride', 750, [['30 ml', 30, 120], ['60 ml', 60, 230], ['180 ml', 180, 640]]],
  ['Whisky', 'Antiquity Blue', 750, [['30 ml', 30, 140], ['60 ml', 60, 270]]],
  ['Vodka', 'Magic Moments', 750, [['30 ml', 30, 90], ['60 ml', 60, 170]]],
  ['Rum', 'Old Monk', 750, [['30 ml', 30, 80], ['60 ml', 60, 150], ['180 ml', 180, 420]]],
  ['Beer', 'Kingfisher Strong', 650, [['Bottle 650 ml', 650, 220]]],
  ['Beer', 'Tuborg', 650, [['Bottle 650 ml', 650, 210]]],
  ['Wine', 'Sula Red', 750, [['Glass 150 ml', 150, 320], ['Bottle 750 ml', 750, 1500]]],
];
const SERVICES = [['Swimming Pool', 'person', 150], ['Spa & Massage', 'session', 1200], ['Bonfire & Music Night', 'setup', 800], ['Railway Station Pickup', 'trip', 900], ['Bike Rental', 'day', 600], ['Konkan Sightseeing Tour', 'person', 700]];
const LAUNDRY = [['Shirt', 40], ['T-Shirt', 40], ['Trousers', 50], ['Kurta', 60], ['Saree', 120], ['Bedsheet', 80], ['Jacket', 150]];
const EVENTS = [
  { type: 'BIRTHDAY', title: "Ananya's 10th Birthday", org: 'Rohan Kulkarni', venue: 8, date: '2026-10-10', slot: 'EVENING', from: 18 * 60, to: 23 * 60, pax: 60, vc: 20000, plate: 350, addons: [], status: 'SETTLED', adv: 10000, created: '2026-09-24' },
  { type: 'ENGAGEMENT', title: 'Sawant & Naik Engagement', org: 'Vinayak Sawant', venue: 7, date: '2026-10-24', slot: 'EVENING', from: 17 * 60, to: 23 * 60, pax: 150, vc: 80000, plate: 400, addons: [[4, 'DJ', 1, 10000]], status: 'SETTLED', adv: 50000, created: '2026-10-02' },
  { type: 'CORPORATE', title: 'Annual Team Offsite - Zenith Infra', org: 'Amit Verma', venue: 8, date: '2026-11-14', slot: 'FULL_DAY', from: 9 * 60, to: 19 * 60, pax: 40, vc: 20000, plate: 300, addons: [], status: 'SETTLED', adv: 15000, created: '2026-10-28' },
  { type: 'RECEPTION', title: 'Patil & Desai Wedding Reception', org: 'Mahesh Patil', venue: 7, date: '2026-12-07', slot: 'EVENING', from: 18 * 60, to: 23 * 60 + 30, pax: 250, vc: 80000, plate: 450, addons: [[4, 'DJ', 1, 10000], [5, 'Chair', 250, 50]], status: 'SETTLED', adv: 100000, created: '2026-11-08' },
  { type: 'BIRTHDAY', title: "Kavita's 40th Birthday Dinner", org: 'Kavita Joshi', venue: 8, date: '2026-11-22', slot: 'EVENING', from: 19 * 60, to: 23 * 60, pax: 45, vc: 20000, plate: 400, addons: [], status: 'CANCELLED', adv: 0, created: '2026-11-05', cancel: 'Family event postponed' },
  { type: 'WEDDING', title: 'Shetty & Fernandes Wedding', org: 'Daniel Fernandes', venue: 7, date: '2026-12-26', slot: 'FULL_DAY', from: 10 * 60, to: 23 * 60, pax: 300, vc: 80000, plate: 500, addons: [[4, 'DJ', 1, 10000], [5, 'Chair', 300, 50]], status: 'CONFIRMED', adv: 75000, created: '2026-12-03' },
  { type: 'OTHER', title: 'New Year Gala Dinner', org: 'Sagar Naik', venue: 8, date: '2026-12-31', slot: 'EVENING', from: 20 * 60, to: 23 * 60 + 59, pax: 120, vc: 20000, plate: 650, addons: [[4, 'DJ', 1, 10000]], status: 'CONFIRMED', adv: 25000, created: '2026-12-10' },
];
const INCOME_CATS = ['Shop / Space Rent', 'Commission & Referral', 'Scrap & Other Sales', 'Interest Received'];

function buildEvents() {
  return EVENTS.map((e) => {
    const catering = e.pax * e.plate;
    const addonTotal = e.addons.reduce((t, a) => t + a[2] * a[3], 0);
    const venueSide = e.vc + addonTotal;
    const total = venueSide + catering;
    const ev = { ...e, catering, addonTotal, venueSide, total, createdMin: 11 * 60 + ri(0, 180) };
    ev.breakdown = JSON.stringify({ lines: [{ label: 'Venue hire', note: e.slot === 'FULL_DAY' ? '1 day' : 'Evening', amount: e.vc, side: 'VENUE' }, { label: 'Catering', note: `${e.pax} plates × ${e.plate}`, quantity: e.pax, unitAmount: e.plate, amount: catering, side: 'FOOD' }, ...e.addons.map((a) => ({ label: a[1] === 'DJ' ? 'DJ & Sound System' : 'Chair', quantity: a[2], unitAmount: a[3], amount: a[2] * a[3], side: 'VENUE' }))], billablePax: e.pax });
    const method = pick(['UPI', 'CARD', 'CASH']);
    if (e.adv > 0) { const t = tax(e.adv, 18); ev.receipt = { ts: at(e.created, ev.createdMin + 5), amount: e.adv, ...t, method: pick(['UPI', 'CASH']), ref: null, stay: total }; }
    if (e.status === 'SETTLED') {
      const vt = tax(venueSide, 18), ft = tax(catering, 5);
      const due = total - e.adv;
      ev.invoice = { ts: at(addDays(e.date, 1), 10 * 60 + 30), room: venueSide, cgst: vt.cgst, sgst: vt.sgst, food: catering, fcgst: ft.cgst, fsgst: ft.sgst, bar: 0, svc: 0, scgst: 0, ssgst: 0, total, prepaid: e.adv, due, method, ref: method === 'CASH' ? null : digits(12), split: false, event: true };
    }
    return ev;
  });
}

function genExtras(bookings, barMenu, svcCat, lndCat) {
  for (const b of bookings) {
    b.bars = []; b.svcs = []; b.laundry = [];
    if (b.status !== 'CHECKED_IN' && b.status !== 'CHECKED_OUT') continue;
    const inH = b.status === 'CHECKED_IN';
    const lastDay = addDays(b.s.co, -1) > TODAY ? TODAY : addDays(b.s.co, -1);
    const when = (min) => { const date = addDays(b.s.ci, ri(0, Math.max(0, diffDays(b.s.ci, lastDay)))); let m = date === b.s.ci ? Math.max(min, b.inMin + 30) : min; if (date === TODAY) m = Math.min(m, NOW_MIN - 25); return { date, min: m }; };
    if (inH ? rnd() < 0.85 : rnd() < 0.15) {
      for (let i = 0, c = inH ? ri(1, 2) : 1; i < c; i++) {
        const lines = [];
        for (let k = 0, n = ri(1, 3); k < n; k++) { const mi = pick(barMenu); const qty = ri(1, 3); lines.push({ mi, qty, line: mi.price * qty }); }
        b.bars.push({ ...when(ri(18 * 60, 22 * 60)), lines, gross: foodTotal(lines), roomId: pick(b.s.rooms).id });
      }
    }
    if (inH ? rnd() < 0.6 : rnd() < 0.18) {
      const sv = pick(svcCat);
      const qty = sv.unit === 'person' ? ri(1, Math.max(1, b.g.adults)) : 1;
      b.svcs.push({ ...when(ri(11 * 60, 17 * 60)), sv, qty, gross: sv.price * qty, roomId: pick(b.s.rooms).id });
    }
    if (inH ? rnd() < 0.55 : rnd() < 0.12) {
      const lines = [];
      const used = new Set();
      for (let k = 0, n = ri(2, 4); k < n; k++) { const it = pick(lndCat); if (used.has(it.name)) continue; used.add(it.name); const qty = ri(1, 3); lines.push({ it, qty, line: it.price * qty }); }
      const w = when(ri(9 * 60, 12 * 60));
      const status = inH ? pick(['RECEIVED', 'READY', 'DELIVERED']) : 'DELIVERED';
      b.laundry.push({ ...w, lines, gross: foodTotal(lines), status, pieces: lines.reduce((t, l) => t + l.qty, 0), roomId: pick(b.s.rooms).id });
    }
  }
}

function genSolo(barMenu, svcCat, barTableLabels) {
  const rd = () => addDays(FIRST_DAY, ri(0, diffDays(FIRST_DAY, TODAY)));
  const bills = Array.from({ length: 26 }, () => {
    const date = rd();
    const lines = [];
    for (let k = 0, n = ri(1, 4); k < n; k++) { const mi = pick(barMenu); const qty = ri(1, 3); lines.push({ mi, qty, line: mi.price * qty }); }
    const method = wpick([['UPI', 45], ['CASH', 40], ['CARD', 15]]);
    const table = rnd() < 0.4 ? pick(barTableLabels) : null;
    return { date, min: clampToday(date, ri(17 * 60, 22 * 60 + 30)), lines, gross: foodTotal(lines), method, table, guest: rnd() < 0.3 ? `${pick(FIRST_M)} ${pick(LAST)}` : null };
  });
  const visits = Array.from({ length: 9 }, () => {
    const date = rd();
    const sv = pick(svcCat.filter((x) => ['Swimming Pool', 'Bike Rental', 'Konkan Sightseeing Tour', 'Bonfire & Music Night'].includes(x.name)));
    const qty = sv.unit === 'person' ? ri(2, 6) : 1;
    const gross = sv.price * qty;
    const method = wpick([['UPI', 55], ['CASH', 35], ['CARD', 10]]);
    const t = tax(gross, 18);
    const min = clampToday(date, ri(10 * 60, 18 * 60));
    return { date, min, sv, qty, gross, guest: `${pick([...FIRST_M, ...FIRST_F])} ${pick(LAST)}`, phone: phone(), invoice: { ts: at(date, min + 40), gross, ...t, method, ref: method === 'CASH' ? null : digits(12) } };
  });
  return { bills, visits };
}

// ---------- main ----------
async function undo(pool) {
  if (!fs.existsSync(BASELINE)) throw new Error('No baseline file — nothing to undo.');
  const base = JSON.parse(fs.readFileSync(BASELINE, 'utf8'));
  const m = base.maxes;
  const sqlText = `
SET XACT_ABORT ON; BEGIN TRAN;
DELETE FROM dbo.bar_stock_movements WHERE lodge_id=${LODGE} AND id>${m.bar_stock_movements};
DELETE FROM dbo.bar_order_items WHERE id>${m.bar_order_items} AND order_id IN (SELECT id FROM dbo.bar_orders WHERE lodge_id=${LODGE});
DELETE FROM dbo.bar_orders WHERE lodge_id=${LODGE} AND id>${m.bar_orders};
DELETE FROM dbo.bar_bill_payments WHERE id>${m.bar_bill_payments} AND bill_id IN (SELECT id FROM dbo.bar_bills WHERE lodge_id=${LODGE});
DELETE FROM dbo.bar_bills WHERE lodge_id=${LODGE} AND id>${m.bar_bills};
DELETE FROM dbo.bar_menu_items WHERE lodge_id=${LODGE} AND id>${m.bar_menu_items};
DELETE FROM dbo.bar_products WHERE lodge_id=${LODGE} AND id>${m.bar_products};
DELETE FROM dbo.bar_categories WHERE lodge_id=${LODGE} AND id>${m.bar_categories};
DELETE FROM dbo.service_usages WHERE lodge_id=${LODGE} AND id>${m.service_usages};
DELETE FROM dbo.laundry_order_items WHERE id>${m.laundry_order_items} AND order_id IN (SELECT id FROM dbo.laundry_orders WHERE lodge_id=${LODGE});
DELETE FROM dbo.laundry_orders WHERE lodge_id=${LODGE} AND id>${m.laundry_orders};
DELETE FROM dbo.lodge_services WHERE lodge_id=${LODGE} AND id>${m.lodge_services};
DELETE FROM dbo.income_receipts WHERE id>${m.income_receipts} AND income_id IN (SELECT id FROM dbo.income_entries WHERE lodge_id=${LODGE});
DELETE FROM dbo.income_entries WHERE lodge_id=${LODGE} AND id>${m.income_entries};
DELETE FROM dbo.income_categories WHERE lodge_id=${LODGE} AND id>${m.income_categories};
DELETE FROM dbo.payment_lines WHERE lodge_id=${LODGE} AND id>${m.payment_lines};
DELETE FROM dbo.food_order_items WHERE id>${m.food_order_items} AND order_id IN (SELECT id FROM dbo.food_orders WHERE lodge_id=${LODGE});
DELETE FROM dbo.food_orders WHERE lodge_id=${LODGE} AND id>${m.food_orders};
DELETE FROM dbo.invoices WHERE lodge_id=${LODGE} AND id>${m.invoices};
DELETE FROM dbo.advance_receipts WHERE lodge_id=${LODGE} AND id>${m.advance_receipts};
DELETE FROM dbo.feedback_requests WHERE lodge_id=${LODGE} AND id>${m.feedback_requests};
DELETE FROM dbo.housekeeping_log WHERE lodge_id=${LODGE} AND id>${m.housekeeping_log};
DELETE FROM dbo.channel_events WHERE lodge_id=${LODGE} AND id>${m.channel_events};
DELETE FROM dbo.ai_scan_log WHERE lodge_id=${LODGE} AND id>${m.ai_scan_log};
DELETE FROM dbo.booking_vehicles WHERE id>${m.booking_vehicles} AND booking_id IN (SELECT id FROM dbo.bookings WHERE lodge_id=${LODGE} AND id>${m.bookings});
DELETE FROM dbo.booking_guests WHERE id>${m.booking_guests} AND booking_id IN (SELECT id FROM dbo.bookings WHERE lodge_id=${LODGE} AND id>${m.bookings});
DELETE FROM dbo.booking_rooms WHERE id>${m.booking_rooms} AND booking_id IN (SELECT id FROM dbo.bookings WHERE lodge_id=${LODGE} AND id>${m.bookings});
DELETE FROM dbo.bookings WHERE lodge_id=${LODGE} AND id>${m.bookings};
DELETE FROM dbo.customers WHERE lodge_id=${LODGE} AND id>${m.customers};
DELETE FROM dbo.event_booking_addons WHERE id>${m.event_booking_addons} AND event_booking_id IN (SELECT id FROM dbo.event_bookings WHERE lodge_id=${LODGE} AND id>${m.event_bookings});
DELETE FROM dbo.event_bookings WHERE lodge_id=${LODGE} AND id>${m.event_bookings};
DELETE FROM dbo.expense_payments WHERE id>${m.expense_payments} AND expense_id IN (SELECT id FROM dbo.expenses WHERE lodge_id=${LODGE});
DELETE FROM dbo.expenses WHERE lodge_id=${LODGE} AND id>${m.expenses};
DELETE FROM dbo.expense_categories WHERE lodge_id=${LODGE} AND id>${m.expense_categories};
DELETE FROM dbo.vendors WHERE lodge_id=${LODGE} AND id>${m.vendors};
DELETE FROM dbo.menu_item_portions WHERE lodge_id=${LODGE} AND id>${m.menu_item_portions};
DELETE FROM dbo.menu_items WHERE lodge_id=${LODGE} AND id>${m.menu_items};
DELETE FROM dbo.menu_categories WHERE lodge_id=${LODGE} AND id>${m.menu_categories};
DELETE FROM dbo.dining_tables WHERE lodge_id=${LODGE} AND id>${m.dining_tables};
DELETE FROM dbo.channel_room_maps WHERE lodge_id=${LODGE} AND id>${m.channel_room_maps};
${base.hadConn ? '' : `DELETE FROM dbo.channel_connections WHERE lodge_id=${LODGE};`}
${(base.createdHk || []).length ? `DELETE FROM dbo.housekeeping_rooms WHERE lodge_id=${LODGE} AND room_id IN (${base.createdHk.join(',')});` : ''}
UPDATE dbo.lodge_settings SET ai_scan_credits=${base.settings.ai_scan_credits}, channel_manager=${base.settings.channel_manager ? 1 : 0} WHERE lodge_id=${LODGE};
COMMIT;`;
  await pool.request().batch(sqlText);
  const c = base.counters;
  if (c) {
    const mkeys = (o) => Object.keys(o).map((k) => `'${k}'`).join(',') || "''";
    let t = `DELETE FROM dbo.invoice_series WHERE lodge_id=${LODGE} AND series_type NOT IN (${Object.keys(c.series).map((k) => `'${k}'`).join(',')});`;
    for (const [k, v] of Object.entries(c.series)) t += `UPDATE dbo.invoice_series SET next_number=${v} WHERE lodge_id=${LODGE} AND series_type='${k}';`;
    t += `DELETE FROM dbo.booking_sequences WHERE lodge_id=${LODGE} AND CONVERT(varchar(7),seq_date,23) NOT IN (${mkeys(c.bseq)});`;
    for (const [k, v] of Object.entries(c.bseq)) t += `UPDATE dbo.booking_sequences SET next_number=${v} WHERE lodge_id=${LODGE} AND CONVERT(varchar(7),seq_date,23)='${k}';`;
    t += `DELETE FROM dbo.event_sequences WHERE lodge_id=${LODGE} AND CONVERT(varchar(7),seq_date,23) NOT IN (${mkeys(c.eseq)});`;
    for (const [k, v] of Object.entries(c.eseq)) t += `UPDATE dbo.event_sequences SET next_number=${v} WHERE lodge_id=${LODGE} AND CONVERT(varchar(7),seq_date,23)='${k}';`;
    t += `DELETE FROM dbo.food_order_counters WHERE lodge_id=${LODGE} AND order_date NOT IN (${mkeys(c.fcount)});`;
    for (const [k, v] of Object.entries(c.fcount)) t += `UPDATE dbo.food_order_counters SET next_number=${v} WHERE lodge_id=${LODGE} AND order_date='${k}';`;
    await pool.request().batch(t);
  }
  for (const f of base.files || []) fs.rmSync(path.join(ID_DIR, f), { force: true });
  console.log('Demo data removed and number counters restored.');
}

async function idImage(file, type, name, number, dob) {
  const label = { AADHAAR: 'AADHAAR (SAMPLE)', DRIVING_LICENSE: 'DRIVING LICENCE (SAMPLE)', VOTER_ID: 'VOTER ID (SAMPLE)', PAN: 'PAN CARD (SAMPLE)', PASSPORT: 'PASSPORT (SAMPLE)', OTHER: 'ID CARD (SAMPLE)' }[type];
  const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;');
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="640" height="400"><rect width="640" height="400" rx="22" fill="#f4efe3"/><rect width="640" height="70" rx="22" fill="#d9822b"/><rect y="40" width="640" height="30" fill="#d9822b"/><text x="28" y="46" font-family="Arial" font-size="26" font-weight="bold" fill="#fff">${label}</text><rect x="28" y="110" width="130" height="160" rx="8" fill="#cfc8b8"/><circle cx="93" cy="172" r="32" fill="#a89f8c"/><rect x="58" y="212" width="70" height="50" rx="24" fill="#a89f8c"/><text x="190" y="140" font-family="Arial" font-size="15" fill="#777">Name</text><text x="190" y="168" font-family="Arial" font-size="26" font-weight="bold" fill="#222">${esc(name)}</text><text x="190" y="212" font-family="Arial" font-size="15" fill="#777">Date of birth</text><text x="190" y="238" font-family="Arial" font-size="22" fill="#222">${esc(dob)}</text><text x="28" y="330" font-family="Courier New" font-size="34" font-weight="bold" letter-spacing="3" fill="#222">${esc(number)}</text><text x="28" y="378" font-family="Arial" font-size="14" fill="#b33">DEMO DATA - NOT A REAL DOCUMENT</text></svg>`;
  await sharp(Buffer.from(svg)).png().toFile(path.join(ID_DIR, file));
}

async function main() {
  const mode = process.argv[2];
  if (!['--dry', '--run', '--undo'].includes(mode)) { console.log('Use --dry, --run or --undo'); process.exit(1); }
  const pool = await getPool();
  if (mode === '--undo') { await undo(pool); process.exit(0); }
  const ctx = await loadContext(pool);

  // --- menu to use (existing 2 items + new ones) ---
  const menuItems = []; // {name, price, type, cat}
  MENU.forEach(([cat, , items]) => items.forEach(([name, price, type]) => menuItems.push({ name, price, type, cat })));
  const menuForOrders = menuItems; // same objects: ids are filled in on insert
  const tableLabels = ['T1', 'T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'T8', 'Garden 1', 'Garden 2'];

  const { bookings, customers } = buildAll(ctx);
  decorateBookings(ctx, bookings);
  const roomFood = genRoomFood(bookings, menuForOrders);
  const restOrders = genRestaurant(menuForOrders, tableLabels);
  roomFood.forEach((o) => o.booking.foods.push(o));

  // bar / services / laundry catalogue (ids are filled in when inserted)
  const barProds = [], barMenu = [];
  BAR.forEach(([cat, name, ml, sizes]) => { const prod = { cat, name, ml, opening: ml >= 750 ? 9000 : 9100, menu: [] }; sizes.forEach(([label, mlu, price]) => { const mi = { prod, label, ml: mlu, price }; prod.menu.push(mi); barMenu.push(mi); }); barProds.push(prod); });
  const svcCat = SERVICES.map(([name, unit, price]) => ({ name, unit, price }));
  const lndCat = LAUNDRY.map(([name, price]) => ({ name, price }));
  genExtras(bookings, barMenu, svcCat, lndCat);
  const barTableLabels = ['BT1', 'BT2', 'BT3'];
  const solo = genSolo(barMenu, svcCat, barTableLabels);
  const events = buildEvents();

  // ---- invoice / receipt / booking numbers (chronological per series) ----
  const byTs = (a, b) => (a.ts < b.ts ? -1 : a.ts > b.ts ? 1 : 0);
  const bseq = { ...ctx.bseq };
  [...bookings].sort((a, b) => (`${a.createdDate}${hhmm(a.createdMin)}` < `${b.createdDate}${hhmm(b.createdMin)}` ? -1 : 1)).forEach((b) => {
    const m = b.createdDate.slice(0, 7);
    const n = bseq[m] ?? 1;
    bseq[m] = n + 1;
    b.number = `PPS${m.slice(2, 4)}${m.slice(5, 7)}${n < 1000 ? String(n).padStart(3, '0') : n}`;
  });

  const receipts = [], stayInvoices = [], foodInvoices = [];
  for (const b of bookings) {
    if (b.advance > 0) {
      const ts = b.walkIn ? at(b.s.ci, b.inMin ?? b.createdMin) : at(b.createdDate, b.createdMin + 3);
      const t = tax(b.advance, 5);
      b.receipt = { ts, amount: b.advance, ...t, method: b.advMethod, ref: b.advRef, stay: b.total };
      receipts.push(b.receipt);
    }
    if (b.status === 'CHECKED_OUT') {
      const foods = b.foods.filter((o) => !o.cancelled);
      const food = foods.reduce((t, o) => t + foodTotal(o.lines), 0);
      const roomTax = tax(b.total, 5), foodTax = tax(food, 5);
      const prepaid = b.ota ? (b.otaPrepaid ?? 0) : b.advance;
      const bar = b.bars.reduce((t, x) => t + x.gross, 0);
      const svc = [...b.svcs, ...b.laundry].reduce((t, x) => t + x.gross, 0);
      const svcTax = tax(svc, 18);
      const totalAmt = b.total + food + bar + svc;
      const due = Math.max(0, totalAmt - prepaid);
      const split = false;
      const method = wpick([['UPI', 45], ['CASH', 35], ['CARD', 20]]);
      b.invoice = { ts: at(b.s.co, b.outMin), room: b.total, ...roomTax, food, bar, svc, scgst: svcTax.cgst, ssgst: svcTax.sgst, fcgst: foodTax.cgst, fsgst: foodTax.sgst, total: totalAmt, prepaid, due, method, ref: method === 'CASH' ? null : digits(12), split };
      stayInvoices.push(b.invoice);
      foods.forEach((o) => { o.invoiceRef = b.invoice; });
    }
  }
  for (const o of restOrders) if (!o.cancelled && !(o.date === TODAY && o.min > NOW_MIN - 40)) {
    const gross = foodTotal(o.lines);
    const t = tax(gross, 5);
    const method = wpick([['UPI', 48], ['CASH', 38], ['CARD', 14]]);
    o.invoice = { ts: at(o.date, o.min + ri(35, 75)), gross, ...t, method, ref: method === 'CASH' ? null : digits(12), split: false };
    foodInvoices.push(o.invoice);
  }
  receipts.push(...events.filter((e) => e.receipt).map((e) => e.receipt));
  stayInvoices.push(...events.filter((e) => e.invoice).map((e) => e.invoice));
  // numbers
  let n = ctx.series.GST ?? 1; stayInvoices.sort(byTs).forEach((i) => { i.no = String(n++); }); const gstNext = n;
  n = ctx.series.FOOD ?? 1; foodInvoices.sort(byTs).forEach((i) => { i.no = String(n++); }); const foodNext = n;
  n = ctx.series.ADVANCE ?? 1; receipts.sort(byTs).forEach((r) => { r.no = String(n++); }); const advNext = n;
  n = ctx.series.SERVICE ?? 1; solo.visits.map((v) => v.invoice).sort(byTs).forEach((i) => { i.no = String(n++); }); const svcNext = n;
  // events: E-PPS<yymm><seq> by creation month
  const eseq = { ...ctx.eseq };
  [...events].sort((a, b) => (a.created < b.created ? -1 : 1)).forEach((e) => { const m = e.created.slice(0, 7); const k = eseq[m] ?? 1; eseq[m] = k + 1; e.number = `E-PPS${m.slice(2, 4)}${m.slice(5, 7)}${String(k).padStart(3, '0')}`; });
  // bar order numbers per day, laundry tags, bar bill sequence
  const barOrders = [];
  bookings.forEach((b) => b.bars.forEach((x) => barOrders.push(x)));
  solo.bills.forEach((x) => barOrders.push(x));
  const bnext = {};
  barOrders.sort((a, b) => (a.date + hhmm(a.min) < b.date + hhmm(b.min) ? -1 : 1)).forEach((x) => { x.no = bnext[x.date] ?? 1; bnext[x.date] = x.no + 1; });
  solo.bills.sort((a, b) => (a.date + hhmm(a.min) < b.date + hhmm(b.min) ? -1 : 1)).forEach((x, i) => { x.seq = i + 1; });
  const laundryAll = [];
  bookings.forEach((b) => b.laundry.forEach((x) => { x.b = b; laundryAll.push(x); }));
  laundryAll.sort((a, b) => (a.date + hhmm(a.min) < b.date + hhmm(b.min) ? -1 : 1)).forEach((x, i) => { x.tag = i + 1; });
  // bar stock: opening, one restock on 5 Nov, then every sale in time order
  const stockEvents = [];
  barProds.forEach((pr) => { pr.bal = pr.opening; stockEvents.push({ ts: `${FIRST_DAY}T08:00`, pr, ml: pr.opening, reason: 'OPENING' }); stockEvents.push({ ts: '2026-11-05T09:00', pr, ml: 6000, reason: 'PURCHASE' }); });
  barOrders.forEach((o) => o.lines.forEach((l) => stockEvents.push({ ts: `${o.date}T${hhmm(o.min)}`, pr: l.mi.prod, ml: -(l.mi.ml * l.qty), reason: 'SALE', line: l })));
  stockEvents.sort((a, b) => (a.ts < b.ts ? -1 : 1)).forEach((ev) => { ev.pr.bal += ev.ml; ev.bal = ev.pr.bal; if (ev.line) ev.line.bal = ev.bal; });

  // ---- food order numbering per date ----
  const allOrders = [...roomFood, ...restOrders];
  const fnext = { ...ctx.fcount };
  allOrders.sort((a, b) => (a.date + hhmm(a.min) < b.date + hhmm(b.min) ? -1 : 1)).forEach((o) => { o.no = fnext[o.date] ?? 1; fnext[o.date] = o.no + 1; o.token = token(); });

  // ---- summary ----
  const money = (arr, f) => arr.reduce((t, x) => t + f(x), 0);
  const byStatus = bookings.reduce((m, b) => ((m[b.status] = (m[b.status] || 0) + 1), m), {});
  const otaCount = bookings.filter((b) => b.ota).length;
  console.log({ bookings: bookings.length, byStatus, ota: otaCount, customers: customers.length, scannedBookings: bookings.filter((b) => b.scanned).length, foodOrders: allOrders.length, roomBilledOrders: roomFood.length, stayInvoices: stayInvoices.length, foodInvoices: foodInvoices.length, advanceReceipts: receipts.length, roomRevenue: money(stayInvoices, (i) => i.room), foodRevenueStay: money(stayInvoices, (i) => i.food), foodRevenueRestaurant: money(foodInvoices, (i) => i.gross) });
  if (mode === '--dry') process.exit(0);

  // ================= WRITE =================
  if (fs.existsSync(BASELINE)) throw new Error('A demo baseline already exists. Run --undo first (or delete scripts/_demo-baseline.json if you are sure).');
  fs.writeFileSync(BASELINE, JSON.stringify({ maxes: ctx.maxes, settings: { ai_scan_credits: String(ctx.settings.ai_scan_credits), channel_manager: ctx.settings.channel_manager }, hadConn: ctx.hasConn, createdHk: [], files: [], counters: { series: ctx.series, bseq: ctx.bseq, fcount: ctx.fcount, eseq: ctx.eseq } }, null, 2));
  const base = JSON.parse(fs.readFileSync(BASELINE, 'utf8'));
  const retry = async (fn) => { for (let k = 0; ; k++) { try { return await fn(); } catch (e) { if (k >= 5 || !/ECONNRESET|ETIMEOUT|ECONNCLOSED|Connection lost|socket|deadlock|1205/i.test(`${e.code} ${e.message}`)) throw e; console.log('  transient DB error, retrying…'); await new Promise((r) => setTimeout(r, 1500 * (k + 1))); } } };
  const run = (text) => retry(() => pool.request().batch(`SET XACT_ABORT ON; BEGIN TRAN;\n${text}\nCOMMIT;`));
  const runMany = async (items, size, build) => { for (let i = 0; i < items.length; i += size) await run(items.slice(i, i + size).map(build).join('\n')); };
  const conc = async (items, k, fn) => { let i = 0; await Promise.all(Array.from({ length: k }, async () => { while (i < items.length) { const it = items[i++]; await fn(it); } })); };
  const sqlOnly = (t) => retry(() => pool.request().batch(t));

  // 1. menu, tables, vendors, categories
  console.log('menu & tables…');
  const catIds = {}, itemIds = {};
  for (const [cat, sort] of MENU.map((m) => [m[0], m[1]])) {
    const r = await sqlOnly(`${ins('menu_categories', { lodge_id: LODGE, name: cat, sort_order: sort })} SELECT SCOPE_IDENTITY() id;`);
    catIds[cat] = Number(r.recordset[0].id);
  }
  for (const m of menuItems) {
    const r = await sqlOnly(`${ins('menu_items', { lodge_id: LODGE, category_id: catIds[m.cat], name: m.name, price: m.price, food_type: m.type, sort_order: 0 })} SELECT SCOPE_IDENTITY() id;`);
    m.id = Number(r.recordset[0].id);
    if (PORTIONED[m.name]) {
      m.portions = {};
      for (const [label, price] of PORTIONED[m.name]) {
        const pr = await sqlOnly(`${ins('menu_item_portions', { lodge_id: LODGE, item_id: m.id, label, price, sort_order: 0 })} SELECT SCOPE_IDENTITY() id;`);
        m.portions[label] = Number(pr.recordset[0].id);
      }
    }
  }
  const tableIds = { T1: 16, T2: 17 };
  for (const label of tableLabels.filter((l) => !tableIds[l])) {
    const r = await sqlOnly(`${ins('dining_tables', { lodge_id: LODGE, label, seats: pick([2, 4, 4, 6]), qr_token: token(), area: 'RESTAURANT' })} SELECT SCOPE_IDENTITY() id;`);
    tableIds[label] = Number(r.recordset[0].id);
  }
  // expense side
  const catx = {};
  for (const name of ['Kitchen & Groceries', 'Housekeeping & Laundry', 'Marketing & Commissions', 'Internet & Phone', 'Repairs & Maintenance']) {
    const r = await sqlOnly(`${ins('expense_categories', { lodge_id: LODGE, name })} SELECT SCOPE_IDENTITY() id;`);
    catx[name] = Number(r.recordset[0].id);
  }
  catx.Utilities = 7; catx.Salaries = 8;
  const vend = {};
  for (const [name, person, ph, spec] of [['Sawantwadi Provisions', 'Mahesh Kamat', '9822011001', 'Grocery & staples'], ['Konkan Fresh Fish Market', 'Dilip Naik', '9822011002', 'Fish & seafood'], ['Shree Vegetables', 'Ramesh Parab', '9822011003', 'Fresh vegetables'], ['Sparkle Housekeeping Supplies', 'Anil Joshi', '9822011004', 'Cleaning & linen'], ['Konkan Gas Agency', 'Sunil Sawant', '9822011005', 'LPG cylinders']]) {
    const r = await sqlOnly(`${ins('vendors', { lodge_id: LODGE, name, contact_person: person, phone: ph, specialty: spec, kind: 'expense' })} SELECT SCOPE_IDENTITY() id;`);
    vend[name] = Number(r.recordset[0].id);
  }

  // 1b. bar, services, laundry catalogue, income categories
  console.log('bar / services / income setup…');
  const barCat = {};
  for (const name of [...new Set(BAR.map((x) => x[0]))]) { const r = await sqlOnly(`${ins('bar_categories', { lodge_id: LODGE, name, sort_order: 0 })} SELECT SCOPE_IDENTITY() id;`); barCat[name] = Number(r.recordset[0].id); }
  for (const pr of barProds) {
    const r = await sqlOnly(`${ins('bar_products', { lodge_id: LODGE, category_id: barCat[pr.cat], name: pr.name, bottle_ml: pr.ml, stock_ml: 0, low_stock_ml: 1500 })} SELECT SCOPE_IDENTITY() id;`);
    pr.id = Number(r.recordset[0].id);
    for (const mi of pr.menu) { const m = await sqlOnly(`${ins('bar_menu_items', { lodge_id: LODGE, product_id: pr.id, size_label: mi.label, ml_per_unit: mi.ml, price: mi.price })} SELECT SCOPE_IDENTITY() id;`); mi.id = Number(m.recordset[0].id); }
  }
  for (const label of barTableLabels) { const r = await sqlOnly(`${ins('dining_tables', { lodge_id: LODGE, label, seats: 4, qr_token: token(), area: 'BAR' })} SELECT SCOPE_IDENTITY() id;`); tableIds[label] = Number(r.recordset[0].id); }
  for (const sv of svcCat) { const r = await sqlOnly(`${ins('lodge_services', { lodge_id: LODGE, name: sv.name, unit_label: sv.unit, price: sv.price, gst_rate_percent: 18, is_laundry: false })} SELECT SCOPE_IDENTITY() id;`); sv.id = Number(r.recordset[0].id); }
  for (const it of lndCat) { const r = await sqlOnly(`${ins('lodge_services', { lodge_id: LODGE, name: it.name, unit_label: 'piece', price: it.price, gst_rate_percent: 18, is_laundry: true })} SELECT SCOPE_IDENTITY() id;`); it.id = Number(r.recordset[0].id); }
  const incCat = {};
  for (const name of INCOME_CATS) { const r = await sqlOnly(`${ins('income_categories', { lodge_id: LODGE, name })} SELECT SCOPE_IDENTITY() id;`); incCat[name] = Number(r.recordset[0].id); }
  const payer = {};
  for (const [name, person, ph] of [['Moti Lake Cafe (tenant)', 'Prakash Dalvi', '9822022001'], ['Konkan Trails Tours', 'Sachin Rane', '9822022002'], ['Sawant Scrap Traders', 'Ravi Sawant', '9822022003']]) { const r = await sqlOnly(`${ins('vendors', { lodge_id: LODGE, name, contact_person: person, phone: ph, kind: 'income' })} SELECT SCOPE_IDENTITY() id;`); payer[name] = Number(r.recordset[0].id); }

  // 2. customers
  console.log('customers…');
  const custRows = customers.filter((c) => c.phone);
  for (let i = 0; i < custRows.length; i += 80) {
    const chunk = custRows.slice(i, i + 80);
    await sqlOnly(chunk.map((c) => ins('customers', { lodge_id: LODGE, phone: c.phone, name: c.name, email: rnd() < 0.3 ? `${c.name.toLowerCase().replace(/[^a-z]/g, '.')}@gmail.com` : null, id_proof_type: c.proof.type, id_proof_number: c.proof.number, marketing_opt_in: c.optIn, tags: null, created_at: at(c.firstCreated, 600), updated_at: at(c.firstCreated, 600), date_of_birth: c.dob })).join('\n'));
  }
  const idRes = await sqlOnly(`SELECT id, phone FROM dbo.customers WHERE lodge_id=${LODGE} AND id>${ctx.maxes.customers}`);
  const idByPhone = Object.fromEntries(idRes.recordset.map((r) => [r.phone, Number(r.id)]));
  customers.forEach((c) => { c.id = c.phone ? idByPhone[c.phone] : null; });

  // 3. ID images for AI-scanned guests
  console.log('ID images…');
  fs.mkdirSync(ID_DIR, { recursive: true });
  for (const b of bookings) {
    if (!b.scanned) continue;
    const people = [{ name: b.g.name, ...b.cust.proof }, ...b.g.companions.filter((c) => !c.child).map((c) => ({ name: c.name, ...idProof() }))];
    b.people = people;
    for (let i = 0; i < b.docs.length && i < people.length; i++) {
      await idImage(b.docs[i], people[i].type, people[i].name, people[i].number, `${ri(1, 28)}/${ri(1, 12)}/${ri(1960, 2000)}`);
      base.files.push(b.docs[i]);
    }
  }
  fs.writeFileSync(BASELINE, JSON.stringify(base, null, 2));

  // 4. bookings (one transaction each) + their room food + invoices + extras
  console.log('bookings…');
  const logs = [];
  const bookingSql = (b) => {
    const { s } = b;
    const primary = s.rooms[0];
    const breakdown = (nights, room) => JSON.stringify(nights.map((x) => ({ date: x.date, total: x.amount, lines: [{ label: b.ota ? 'OTA rate' : `${room.cat} ₹${inr(x.amount)}`, amount: x.amount, isBase: true }] })));
    const guestsText = [];
    const created = at(b.createdDate, b.createdMin);
    const proof = b.hasId ? b.cust.proof : { type: null, number: null };
    const status = b.status;
    const o = [];
    o.push('DECLARE @b BIGINT, @a BIGINT, @o BIGINT, @i BIGINT, @l BIGINT, @x BIGINT;');
    o.push(ins('bookings', {
      lodge_id: LODGE, room_id: Number(primary.id), guest_name: b.g.name, guest_phone: b.cust.phone || '', num_guests: b.g.adults + b.g.children, num_children: b.g.children,
      id_proof_type: proof.type, id_proof_number: proof.number, id_proof_document: b.scanned ? b.docs[0] : null,
      check_in_date: s.ci, check_out_date: s.co, total_price: b.total, status,
      actual_check_in_at: b.inMin != null ? at(s.ci, b.inMin) : null, actual_check_out_at: status === 'CHECKED_OUT' ? at(s.co, b.outMin) : null,
      advance_amount: b.advance > 0 ? b.advance : null, advance_payment_method: b.advance > 0 ? b.advMethod : null, advance_reference: b.advance > 0 ? b.advRef : null,
      created_by: b.ota ? null : USERS.reception, created_at: created, nightly_breakdown: breakdown(b.nightsPerRoom[0], primary),
      booking_number: b.number, source: b.ota ? 'OTA' : 'DIRECT', channel: b.channel, external_booking_id: b.ota ? b.ext : null,
      pah: b.ota ? b.pah : null, ota_commission: b.ota && status !== 'CANCELLED' ? b.ota_commission : null, ota_prepaid_amount: b.ota ? b.otaPrepaid : null, meal_plan: b.ota ? b.meal : null,
      special_requests: b.ota ? b.request : null, guest_email: b.ota && rnd() < 0.7 ? `${b.g.name.toLowerCase().replace(/[^a-z]/g, '.')}@gmail.com` : null, guest_address: b.ota && rnd() < 0.4 ? `${b.g.city}, ${b.g.state}` : null, ota_booked_on: b.ota ? b.bookedOn : null,
      customer_id: b.cust.id,
      cancel_reason: status === 'CANCELLED' ? (b.ota ? 'Cancelled by guest on the OTA' : pick(['Change of plans', 'Guest unwell', 'Found another trip date'])) : null,
      cancelled_at: status === 'CANCELLED' ? at(addDays(b.createdDate, ri(0, 2)) > TODAY ? TODAY : addDays(b.createdDate, ri(0, 2)), 600) : null,
      ota_payout_amount: b.ota && status === 'CHECKED_OUT' && b.otaPrepaid && addDays(s.co, 7) <= TODAY ? r2(b.otaPrepaid - b.ota_commission) : null,
      ota_payout_date: b.ota && status === 'CHECKED_OUT' && b.otaPrepaid && addDays(s.co, 7) <= TODAY ? addDays(s.co, 7) : null,
      ota_payout_method: b.ota && status === 'CHECKED_OUT' && b.otaPrepaid && addDays(s.co, 7) <= TODAY ? 'BANK_TRANSFER' : null,
      ota_payout_reference: b.ota && status === 'CHECKED_OUT' && b.otaPrepaid && addDays(s.co, 7) <= TODAY ? `NEFT${digits(10)}` : null,
    }));
    o.push('SET @b = SCOPE_IDENTITY();');
    s.rooms.forEach((room, k) => {
      o.push(ins('booking_rooms', {
        booking_id: raw('@b'), room_id: Number(room.id), check_in_date: s.ci, check_out_date: s.co, status,
        actual_check_in_at: b.inMin != null ? at(s.ci, b.inMin) : null, actual_check_out_at: status === 'CHECKED_OUT' ? at(s.co, b.outMin) : null,
        total_price: b.nightsPerRoom[k].reduce((t, x) => t + x.amount, 0), nightly_breakdown: breakdown(b.nightsPerRoom[k], room), rate_snapshot: b.nightsPerRoom[k][0].amount,
      }));
    });
    // guests
    if (status !== 'CANCELLED') {
      o.push(ins('booking_guests', { booking_id: raw('@b'), guest_name: b.g.name, guest_phone: b.cust.phone || null, id_proof_type: proof.type, id_proof_number: proof.number, id_proof_document: b.scanned ? b.docs[0] : null, is_child: false, customer_id: b.cust.id, created_at: created }));
      let docIdx = 1;
      b.g.companions.forEach((c, k) => {
        const pe = b.people?.[docIdx];
        const hasDoc = b.scanned && !c.child && docIdx < b.docs.length;
        if (!c.child && b.hasId) o.push(ins('booking_guests', { booking_id: raw('@b'), guest_name: c.name, id_proof_type: pe ? pe.type : b.hasId ? 'AADHAAR' : null, id_proof_number: pe ? pe.number : b.hasId ? digits(12) : null, id_proof_document: hasDoc ? b.docs[docIdx] : null, is_child: false, created_at: created }));
        else o.push(ins('booking_guests', { booking_id: raw('@b'), guest_name: c.name, is_child: c.child, created_at: created }));
        if (!c.child) docIdx++;
      });
      if (b.vehicle) o.push(ins('booking_vehicles', { booking_id: raw('@b'), vehicle_number: `${pick(['MH07', 'MH07', 'MH09', 'MH12', 'GA03', 'KA22', 'MH04'])}${pick(['AB', 'CD', 'EF', 'GH', 'JK', 'AX', 'BZ'])}${ri(1000, 9999)}`, vehicle_type: wpick([['FOUR_WHEELER', 80], ['TWO_WHEELER', 14], ['TRAVELLER', 6]]) }));
    }
    // advance receipt
    if (b.receipt) {
      const r = b.receipt;
      o.push(ins('advance_receipts', { lodge_id: LODGE, booking_id: raw('@b'), receipt_number: r.no, document_type: 'RECEIPT_VOUCHER', billing_side: 'GST', amount_received: r.amount, cgst_amount: r.cgst, sgst_amount: r.sgst, rate_percent: 5, stay_total: r.stay, payment_method: r.method, payment_reference: r.ref, created_by: USERS.reception, created_at: r.ts }));
      o.push('SET @a = SCOPE_IDENTITY();');
      o.push(ins('payment_lines', { lodge_id: LODGE, advance_receipt_id: raw('@a'), method: r.method, amount: r.amount, reference: r.ref, created_at: r.ts }));
    }
    // room food
    for (const f of b.foods) {
      const placed = at(f.date, f.min), acc = at(f.date, f.min + 2), ready = at(f.date, f.min + ri(15, 30)), deliv = at(f.date, f.min + ri(25, 40));
      const done = !f.cancelled;
      o.push(ins('food_orders', { lodge_id: LODGE, order_date: f.date, order_number: f.no, source: 'ROOM', room_id: f.roomId, booking_id: raw('@b'), guest_name: f.guest, guest_phone: f.phone, status: f.cancelled ? 'CANCELLED' : 'DELIVERED', subtotal: foodTotal(f.lines), placed_at: placed, accepted_at: acc, ready_at: f.cancelled ? null : ready, delivered_at: done ? deliv : null, cancelled_at: f.cancelled ? at(f.date, f.min + 9) : null, cancel_reason: f.cancelled ? 'Guest changed their mind' : null, created_by: pick([USERS.reception, USERS.captain]), public_token: f.token, invoice_id: null, on_room_bill: true, ready_to_bill_at: done ? deliv : null }));
      o.push('SET @o = SCOPE_IDENTITY();');
      f.lines.forEach((l) => o.push(ins('food_order_items', { order_id: raw('@o'), menu_item_id: l.it.id, item_name: l.name, unit_price: l.price, quantity: l.qty, line_total: l.line, portion_label: l.label, menu_item_portion_id: l.label ? l.it.portions[l.label] : null })));
    }
    // bar, services and laundry charged to the room
    for (const x of b.bars) {
      const billed = !!b.invoice;
      o.push(ins('bar_orders', { lodge_id: LODGE, order_date: x.date, order_number: x.no, source: 'ROOM', room_id: x.roomId, booking_id: raw('@b'), guest_name: b.g.name, guest_phone: b.cust.phone || null, status: billed ? 'BILLED' : 'OPEN', subtotal: x.gross, created_by: USERS.captain, created_at: at(x.date, x.min), ready_to_bill_at: at(x.date, x.min + 12), on_room_bill: true }));
      o.push('SET @o = SCOPE_IDENTITY();');
      x.lines.forEach((l) => {
        o.push(ins('bar_order_items', { order_id: raw('@o'), menu_item_id: l.mi.id, product_id: l.mi.prod.id, item_name: l.mi.prod.name, size_label: l.mi.label, ml_per_unit: l.mi.ml, unit_price: l.mi.price, quantity: l.qty, line_total: l.line, delivered_at: at(x.date, x.min + 10) }));
        o.push(ins('bar_stock_movements', { lodge_id: LODGE, product_id: l.mi.prod.id, change_ml: -(l.mi.ml * l.qty), balance_after: l.bal, reason: 'SALE', ref_order_id: raw('@o'), created_by: USERS.captain, created_at: at(x.date, x.min) }));
      });
    }
    for (const x of b.svcs) o.push(ins('service_usages', { lodge_id: LODGE, service_id: x.sv.id, service_name: x.sv.name, unit_label: x.sv.unit, unit_price: x.sv.price, gst_rate_percent: 18, quantity: x.qty, line_total: x.gross, room_id: x.roomId, booking_id: raw('@b'), guest_name: b.g.name, guest_phone: b.cust.phone || null, status: 'COMPLETED', on_room_bill: true, started_at: at(x.date, x.min), completed_at: at(x.date, x.min + 60), created_by: USERS.reception, headcount: x.sv.unit === 'person' ? x.qty : 1 }));
    for (const x of b.laundry) {
      const washed = x.status !== 'RECEIVED';
      const charge = washed ? x.pieces * 8 : null;
      o.push(ins('laundry_orders', { lodge_id: LODGE, tag_number: x.tag, room_id: x.roomId, booking_id: raw('@b'), guest_name: b.g.name, guest_phone: b.cust.phone || null, status: x.status, received_at: at(x.date, x.min), delivered_at: x.status === 'DELIVERED' ? at(x.date, Math.min(x.min + 300, 23 * 60)) : null, created_by: USERS.reception, washed_by: washed ? 'Sai Laundry' : null, wash_charge: charge, washed_back_at: washed ? at(x.date, Math.min(x.min + 270, 23 * 60)) : null }));
      o.push('SET @l = SCOPE_IDENTITY();');
      x.lines.forEach((l) => {
        o.push(ins('laundry_order_items', { order_id: raw('@l'), service_id: l.it.id, item_name: l.it.name, unit_label: 'piece', unit_price: l.it.price, gst_rate_percent: 18, quantity: l.qty }));
        o.push(ins('service_usages', { lodge_id: LODGE, service_id: l.it.id, service_name: l.it.name, unit_label: 'piece', unit_price: l.it.price, gst_rate_percent: 18, quantity: l.qty, line_total: l.line, room_id: x.roomId, booking_id: raw('@b'), guest_name: b.g.name, guest_phone: b.cust.phone || null, status: 'COMPLETED', on_room_bill: true, started_at: at(x.date, x.min), completed_at: at(x.date, x.min), created_by: USERS.reception, laundry_order_id: raw('@l') }));
      });
      if (charge) {
        o.push(ins('expenses', { lodge_id: LODGE, category_id: catx['Housekeeping & Laundry'], title: `Laundry vendor: Sai Laundry (Tag #${x.tag})`, amount: charge, payment_method: 'CASH', expense_date: x.date, created_by: USERS.reception, created_at: at(x.date, x.min + 280), updated_at: at(x.date, x.min + 280), payment_status: 'PAID', amount_paid: charge, laundry_order_id: raw('@l') }));
        o.push('SET @x = SCOPE_IDENTITY();');
        o.push(ins('expense_payments', { expense_id: raw('@x'), amount: charge, payment_method: 'CASH', paid_date: x.date }));
      }
    }
    // stay invoice
    if (b.invoice) {
      const v = b.invoice;
      o.push(ins('invoices', { lodge_id: LODGE, booking_id: raw('@b'), document_type: 'TAX_INVOICE', billing_side: 'GST', invoice_number: v.no, number_series: 'MAIN', room_subtotal: v.room, cgst_amount: v.cgst, sgst_amount: v.sgst, food_subtotal: v.food, food_cgst_amount: v.food ? v.fcgst : 0, food_sgst_amount: v.food ? v.fsgst : 0, bar_subtotal: v.bar, bar_tax_amount: 0, service_subtotal: v.svc, service_cgst_amount: v.scgst, service_sgst_amount: v.ssgst, total_amount: v.total, advance_paid: v.prepaid, balance_collected: v.due, balance_payment_method: v.due > 0 ? v.method : null, balance_reference: v.due > 0 ? v.ref : null, created_by: USERS.reception, created_at: v.ts, track_balance: true }));
      o.push('SET @i = SCOPE_IDENTITY();');
      if (v.due > 0) {
        if (v.split) { const a = Math.round(v.due / 2 / 10) * 10; o.push(ins('payment_lines', { lodge_id: LODGE, invoice_id: raw('@i'), method: 'CASH', amount: a, created_at: v.ts })); o.push(ins('payment_lines', { lodge_id: LODGE, invoice_id: raw('@i'), method: 'UPI', amount: v.due - a, reference: digits(12), created_at: v.ts })); }
        else o.push(ins('payment_lines', { lodge_id: LODGE, invoice_id: raw('@i'), method: v.method, amount: v.due, reference: v.ref, created_at: v.ts }));
      }
      o.push(`UPDATE dbo.food_orders SET invoice_id=@i WHERE booking_id=@b AND on_room_bill=1 AND status='DELIVERED';`);
      o.push('UPDATE dbo.bar_orders SET invoice_id=@i WHERE booking_id=@b AND on_room_bill=1; UPDATE dbo.service_usages SET invoice_id=@i WHERE booking_id=@b AND on_room_bill=1;');
    }
    // feedback (after check-out)
    if (status === 'CHECKED_OUT' && rnd() < 0.7) {
      const sub = rnd() < 0.55;
      const req = at(s.co, b.outMin + 60);
      const rating = wpick([[5, 48], [4, 32], [3, 12], [2, 5], [1, 3]]);
      const comment = rnd() < 0.55 ? pick(rating >= 4 ? ['Very clean rooms and friendly staff.', 'Loved the Malvani food, great value for money.', 'Peaceful location near Moti Lake. Will visit again.', 'Smooth check-in and spotless room.', 'Great stay with family, kids enjoyed it.'] : ['Room was okay but hot water took long.', 'Food service was slow in the evening.', 'AC was noisy at night.']) : null;
      o.push(ins('feedback_requests', { lodge_id: LODGE, booking_id: raw('@b'), token: token(), requested_at: req, rating: sub ? rating : null, comment: sub ? comment : null, submitted_at: sub ? at(addDays(s.co, ri(0, 2)) > TODAY ? TODAY : addDays(s.co, ri(0, 2)), 11 * 60) : null }));
    }
    // housekeeping after checkout
    if (status === 'CHECKED_OUT') {
      for (const room of s.rooms) {
        const st = s.co === TODAY ? Math.min(b.outMin + 20, NOW_MIN - 45) : b.outMin + ri(15, 90);
        const issue = rnd() < 0.06 ? pick(['AC remote not working', 'Bathroom tap leaking', 'Bulb fused near bed', 'Curtain rod loose']) : null;
        const lost = rnd() < 0.035 ? pick(['Phone charger found', 'Spectacles found', 'Kid\'s toy found', 'Umbrella left behind']) : null;
        o.push(ins('housekeeping_log', { lodge_id: LODGE, room_id: Number(room.id), cleaned_by: USERS.reception, started_at: at(s.co, st), done_at: at(s.co, st + ri(22, 45)), issues: issue, lost_found: lost, issue_resolved_at: issue && rnd() < 0.85 ? at(s.co, st + 300) : null, issue_resolved_by: issue ? USERS.owner : null, issue_resolution: issue ? 'Fixed by maintenance' : null, found_closed_at: lost && rnd() < 0.5 ? at(addDays(s.co, 1) > TODAY ? TODAY : addDays(s.co, 1), 12 * 60) : null, found_resolution: lost ? 'Handed back to guest' : null }));
      }
    }
    // AI scan log
    if (b.scanned) {
      const imgs = b.docs.length;
      logs.push(ins('ai_scan_log', { lodge_id: LODGE, user_id: pick([USERS.reception, USERS.reception, USERS.owner]), image_count: imgs, input_tokens: 1800 * imgs + ri(150, 500), output_tokens: 95 * imgs + ri(20, 60), status: 'OK', created_at: at(s.ci, b.inMin - 3) }));
      if (rnd() < 0.07) logs.push(ins('ai_scan_log', { lodge_id: LODGE, user_id: USERS.reception, image_count: 1, input_tokens: null, output_tokens: null, status: 'FAILED', created_at: at(s.ci, b.inMin - 6) }));
    }
    // channel event for OTA
    if (b.ota) {
      const rn = s.rooms[0].cat.toLowerCase();
      const payload = { action: 'book', hotelCode: 'PPS', channel: b.channel, bookingId: b.ext, checkin: s.ci, checkout: s.co, pah: b.pah, amount: { amountAfterTax: b.total, currency: 'INR' }, guest: { firstName: b.g.name.split(' ')[0], lastName: b.g.name.split(' ').slice(1).join(' '), phone: b.cust.phone || '' }, rooms: [{ roomCode: rn, occupancy: { adults: b.g.adults, children: b.g.children }, prices: b.nightsPerRoom[0].map((x) => ({ date: x.date, sellRate: x.amount })) }] };
      o.push(ins('channel_events', { lodge_id: LODGE, hotel_code: 'PPS', channel: b.channel, external_booking_id: b.ext, action: 'book', payload: JSON.stringify(payload), status: 'APPLIED', message: `Booking ${b.number} created.`, booking_id: raw('@b'), received_at: created }));
      if (status === 'CANCELLED') o.push(ins('channel_events', { lodge_id: LODGE, hotel_code: 'PPS', channel: b.channel, external_booking_id: b.ext, action: 'cancel', payload: JSON.stringify({ action: 'cancel', hotelCode: 'PPS', channel: b.channel, bookingId: b.ext }), status: 'APPLIED', message: `Booking ${b.number} cancelled.`, booking_id: raw('@b'), received_at: at(addDays(b.createdDate, 1) > TODAY ? TODAY : addDays(b.createdDate, 1), 15 * 60) }));
    }
    return o.join('\n');
  };
  let done = 0;
  await conc(bookings, 2, async (b) => { await run(bookingSql(b)); if (++done % 50 === 0) console.log(`  ${done}/${bookings.length}`); });
  for (let i = 0; i < logs.length; i += 100) await run(logs.slice(i, i + 100).join('\n'));

  // 5. restaurant orders (table / counter)
  console.log('restaurant orders…');
  const restSql = (f) => {
    const placed = at(f.date, f.min), acc = at(f.date, f.min + 1), ready = at(f.date, f.min + ri(12, 28)), deliv = at(f.date, f.min + ri(20, 35));
    const live = !f.cancelled && !f.invoice; // today's most recent orders still on the pass
    f.liveStatus = rnd() < 0.5 ? 'QUEUED' : 'READY';
    const o = ['DECLARE @o BIGINT, @i BIGINT;'];
    o.push(ins('food_orders', { lodge_id: LODGE, order_date: f.date, order_number: f.no, source: f.source, table_id: f.table ? tableIds[f.table] : null, guest_name: f.guest, guest_phone: f.phone, status: f.cancelled ? 'CANCELLED' : live ? f.liveStatus : 'DELIVERED', subtotal: foodTotal(f.lines), placed_at: placed, accepted_at: acc, ready_at: f.cancelled || (live && f.liveStatus === 'QUEUED') ? null : ready, delivered_at: !f.cancelled && !live ? deliv : null, cancelled_at: f.cancelled ? at(f.date, f.min + 6) : null, cancel_reason: f.cancelled ? 'Customer left before serving' : null, created_by: pick([USERS.captain, USERS.reception]), public_token: f.token, is_parcel: f.parcel, customer_tag: f.parcel ? 'Takeaway' : null }));
    o.push('SET @o = SCOPE_IDENTITY();');
    f.lines.forEach((l) => o.push(ins('food_order_items', { order_id: raw('@o'), menu_item_id: l.it.id, item_name: l.name, unit_price: l.price, quantity: l.qty, line_total: l.line, portion_label: l.label, menu_item_portion_id: l.label ? l.it.portions[l.label] : null })));
    if (f.invoice) {
      const v = f.invoice;
      o.push(ins('invoices', { lodge_id: LODGE, table_id: f.table ? tableIds[f.table] : null, document_type: 'TAX_INVOICE', billing_side: 'GST', invoice_number: v.no, number_series: 'FOOD', room_subtotal: 0, cgst_amount: 0, sgst_amount: 0, food_subtotal: v.gross, food_cgst_amount: v.cgst, food_sgst_amount: v.sgst, total_amount: v.gross, advance_paid: 0, balance_collected: v.gross, balance_payment_method: v.method, balance_reference: v.ref, created_by: USERS.reception, created_at: v.ts, customer_name: f.guest, customer_phone: f.phone }));
      o.push('SET @i = SCOPE_IDENTITY();');
      if (v.split) { const a = Math.round(v.gross / 2 / 10) * 10; o.push(ins('payment_lines', { lodge_id: LODGE, invoice_id: raw('@i'), method: 'CASH', amount: a, created_at: v.ts })); o.push(ins('payment_lines', { lodge_id: LODGE, invoice_id: raw('@i'), method: 'UPI', amount: v.gross - a, reference: digits(12), created_at: v.ts })); }
      else o.push(ins('payment_lines', { lodge_id: LODGE, invoice_id: raw('@i'), method: v.method, amount: v.gross, reference: v.ref, created_at: v.ts }));
      o.push('UPDATE dbo.food_orders SET invoice_id=@i WHERE id=@o;');
    }
    return o.join('\n');
  };
  done = 0;
  await conc(restOrders, 2, async (f) => { await run(restSql(f)); if (++done % 150 === 0) console.log(`  ${done}/${restOrders.length}`); });

  // 6. expenses
  console.log('expenses…');
  const exp = [];
  const E = (date, cat, title, amount, method, vendor = null, pending = false) => exp.push({ date, cat, title, amount, method, vendor, pending });
  for (const [m, label] of [['2026-10', 'October'], ['2026-11', 'November'], ['2026-12', 'December']]) {
    E(`${m}-03`, catx.Salaries, `Staff salaries – ${label} 2026`, m === '2026-12' ? 124000 : 118000, 'UPI');
    E(`${m}-05`, catx.Utilities, `Electricity bill – ${label}`, ri(11, 17) * 1000 + 250, 'UPI');
    E(`${m}-06`, catx['Internet & Phone'], `Broadband & phone – ${label}`, 2360, 'UPI');
    E(`${m}-10`, catx.Utilities, `Water tanker & RO service – ${label}`, ri(3, 5) * 1000, 'CASH');
    E(`${m}-12`, catx['Marketing & Commissions'], `Instagram & Google ads – ${label}`, m === '2026-11' ? 9000 : 5000, 'UPI');
  }
  E('2026-09-30', catx.Salaries, 'Staff salaries – September 2026', 96000, 'UPI');
  E('2026-09-28', catx.Utilities, 'Electricity bill – September', 12850, 'UPI');
  for (let d = '2026-09-19'; d <= TODAY; d = addDays(d, 7)) {
    const busy = d >= '2026-11-01' ? 1.4 : 1;
    E(d, catx['Kitchen & Groceries'], 'Weekly grocery & staples', Math.round((ri(9, 15) * 1000 * busy) / 10) * 10, pick(['UPI', 'CASH']), vend['Sawantwadi Provisions']);
    E(addDays(d, 1), catx['Kitchen & Groceries'], 'Fish & seafood purchase', Math.round(ri(4, 9) * 1000 * busy), 'CASH', vend['Konkan Fresh Fish Market']);
    E(addDays(d, 2), catx['Kitchen & Groceries'], 'Vegetables & dairy', Math.round(ri(3, 6) * 1000 * busy), 'CASH', vend['Shree Vegetables']);
    if (rnd() < 0.5) E(addDays(d, 3), catx['Housekeeping & Laundry'], 'Linen wash & housekeeping supplies', ri(18, 40) * 100, pick(['UPI', 'CASH']), vend['Sparkle Housekeeping Supplies']);
  }
  for (const d of ['2026-10-08', '2026-11-04', '2026-12-02']) E(d, catx['Kitchen & Groceries'], 'LPG commercial cylinders (4)', 7600, 'UPI', vend['Konkan Gas Agency']);
  E('2026-11-02', catx['Repairs & Maintenance'], 'Diwali lighting & decoration', 14500, 'CASH');
  E('2026-10-14', catx['Repairs & Maintenance'], 'AC servicing – 8 units', 9600, 'UPI');
  E('2026-12-09', catx['Repairs & Maintenance'], 'Water heater replacement – Room 7', 11800, 'UPI');
  E('2026-12-14', catx['Housekeeping & Laundry'], 'New bed linen & towels (Christmas season)', 32500, 'UPI', vend['Sparkle Housekeeping Supplies'], true);
  E('2026-12-15', catx['Kitchen & Groceries'], 'Bulk stock for New Year bookings', 21800, 'UPI', vend['Sawantwadi Provisions'], true);
  E('2026-12-16', catx['Repairs & Maintenance'], 'Garden lighting repair', 4200, 'CASH', null, true);
  const expSql = exp.filter((e) => e.date <= TODAY).map((e) => [
    ins('expenses', { lodge_id: LODGE, category_id: e.cat, vendor_id: e.vendor, title: e.title, amount: e.amount, payment_method: e.method, expense_date: e.date, created_by: USERS.accountant, created_at: at(e.date, 11 * 60), updated_at: at(e.date, 11 * 60), payment_status: e.pending ? 'PENDING' : 'PAID', amount_paid: e.pending ? 0 : e.amount }),
    'SET @e = SCOPE_IDENTITY();',
    e.pending ? '' : ins('expense_payments', { expense_id: raw('@e'), amount: e.amount, payment_method: e.method, paid_date: e.date, reference_number: e.method === 'UPI' ? digits(12) : null }),
  ].join('\n'));
  for (let i = 0; i < expSql.length; i += 25) await run(`DECLARE @e BIGINT;\n${expSql.slice(i, i + 25).join('\n')}`);

  // 6b. bar counter/table bills, day-visitor services, events, income
  console.log('bar bills, services, events, income…');
  for (const x of solo.bills) {
    const o = ['DECLARE @bl BIGINT, @o BIGINT;'];
    o.push(ins('bar_bills', { lodge_id: LODGE, bill_seq: x.seq, bill_date: x.date, subtotal: x.gross, tax_percent: 0, tax_amount: 0, total: x.gross, customer_name: x.guest, created_by: USERS.reception, created_at: at(x.date, x.min + 25) }));
    o.push('SET @bl = SCOPE_IDENTITY();');
    o.push(ins('bar_bill_payments', { bill_id: raw('@bl'), method: x.method, amount: x.gross, reference: x.method === 'CASH' ? null : digits(12) }));
    o.push(ins('bar_orders', { lodge_id: LODGE, order_date: x.date, order_number: x.no, source: x.table ? 'TABLE' : 'COUNTER', table_id: x.table ? tableIds[x.table] : null, guest_name: x.guest, status: 'BILLED', subtotal: x.gross, bill_id: raw('@bl'), created_by: USERS.reception, created_at: at(x.date, x.min) }));
    o.push('SET @o = SCOPE_IDENTITY();');
    x.lines.forEach((l) => {
      o.push(ins('bar_order_items', { order_id: raw('@o'), menu_item_id: l.mi.id, product_id: l.mi.prod.id, item_name: l.mi.prod.name, size_label: l.mi.label, ml_per_unit: l.mi.ml, unit_price: l.mi.price, quantity: l.qty, line_total: l.line, delivered_at: at(x.date, x.min + 8) }));
      o.push(ins('bar_stock_movements', { lodge_id: LODGE, product_id: l.mi.prod.id, change_ml: -(l.mi.ml * l.qty), balance_after: l.bal, reason: 'SALE', ref_order_id: raw('@o'), created_by: USERS.reception, created_at: at(x.date, x.min) }));
    });
    await run(o.join('\n'));
  }
  for (const ev of stockEvents.filter((e) => !e.line)) await run(ins('bar_stock_movements', { lodge_id: LODGE, product_id: ev.pr.id, change_ml: ev.ml, balance_after: ev.bal, reason: ev.reason, created_by: USERS.owner, created_at: `${ev.ts}:00+05:30`, note: ev.reason === 'PURCHASE' ? 'Restock from licensed wholesaler' : 'Opening stock' }));
  for (const x of solo.visits) {
    const v = x.invoice;
    const o = ['DECLARE @i BIGINT;'];
    o.push(ins('invoices', { lodge_id: LODGE, document_type: 'TAX_INVOICE', billing_side: 'GST', invoice_number: v.no, number_series: 'SERVICE', room_subtotal: 0, cgst_amount: 0, sgst_amount: 0, service_subtotal: x.gross, service_cgst_amount: v.cgst, service_sgst_amount: v.sgst, total_amount: x.gross, advance_paid: 0, balance_collected: x.gross, balance_payment_method: v.method, balance_reference: v.ref, created_by: USERS.reception, created_at: v.ts, customer_name: x.guest, customer_phone: x.phone }));
    o.push('SET @i = SCOPE_IDENTITY();');
    o.push(ins('payment_lines', { lodge_id: LODGE, invoice_id: raw('@i'), method: v.method, amount: x.gross, reference: v.ref, created_at: v.ts }));
    o.push(ins('service_usages', { lodge_id: LODGE, service_id: x.sv.id, service_name: x.sv.name, unit_label: x.sv.unit, unit_price: x.sv.price, gst_rate_percent: 18, quantity: x.qty, line_total: x.gross, guest_name: x.guest, guest_phone: x.phone, status: 'COMPLETED', on_room_bill: false, invoice_id: raw('@i'), started_at: at(x.date, x.min), completed_at: at(x.date, x.min + 60), created_by: USERS.reception, headcount: x.sv.unit === 'person' ? x.qty : 1 }));
    await run(o.join('\n'));
  }
  for (const e of events) {
    const o = ['DECLARE @e BIGINT, @a BIGINT, @i BIGINT;'];
    o.push(ins('event_bookings', { lodge_id: LODGE, venue_id: e.venue, event_type: e.type, title: e.title, organiser_name: e.org, organiser_phone: phone(), start_at: at(e.date, e.from), end_at: at(e.date, e.to), slot: e.slot, expected_pax: e.pax, guaranteed_pax: e.pax, final_pax: e.status === 'SETTLED' ? e.pax : null, venue_charge: e.vc, per_plate_rate: e.plate, catering_amount: e.catering, addons_total: e.addonTotal, total_amount: e.total, pricing_breakdown: e.breakdown, advance_amount: e.adv > 0 ? e.adv : null, advance_payment_method: e.receipt ? e.receipt.method : null, status: e.status, cancel_reason: e.cancel || null, cancelled_at: e.status === 'CANCELLED' ? at('2026-11-12', 12 * 60) : null, created_by: 24, created_at: at(e.created, e.createdMin), updated_at: at(e.created, e.createdMin), event_number: e.number }));
    o.push('SET @e = SCOPE_IDENTITY();');
    for (const a of e.addons) o.push(ins('event_booking_addons', { event_booking_id: raw('@e'), addon_id: a[0], label: a[1] === 'DJ' ? 'DJ' : 'Chair', quantity: a[2], unit_amount: a[3], agreed_amount: a[2] * a[3] }));
    if (e.receipt) {
      const r = e.receipt;
      o.push(ins('advance_receipts', { lodge_id: LODGE, event_booking_id: raw('@e'), receipt_number: r.no, document_type: 'RECEIPT_VOUCHER', billing_side: 'GST', amount_received: r.amount, cgst_amount: r.cgst, sgst_amount: r.sgst, rate_percent: 18, stay_total: r.stay, payment_method: r.method, payment_reference: r.ref, created_by: 24, created_at: r.ts }));
      o.push('SET @a = SCOPE_IDENTITY();');
      o.push(ins('payment_lines', { lodge_id: LODGE, advance_receipt_id: raw('@a'), method: r.method, amount: r.amount, reference: r.ref, created_at: r.ts }));
    }
    if (e.invoice) {
      const v = e.invoice;
      o.push(ins('invoices', { lodge_id: LODGE, event_booking_id: raw('@e'), document_type: 'TAX_INVOICE', billing_side: 'GST', invoice_number: v.no, number_series: 'MAIN', room_subtotal: v.room, cgst_amount: v.cgst, sgst_amount: v.sgst, food_subtotal: v.food, food_cgst_amount: v.fcgst, food_sgst_amount: v.fsgst, total_amount: v.total, advance_paid: v.prepaid, balance_collected: v.due, balance_payment_method: v.method, balance_reference: v.ref, created_by: 24, created_at: v.ts }));
      o.push('SET @i = SCOPE_IDENTITY();');
      o.push(ins('payment_lines', { lodge_id: LODGE, invoice_id: raw('@i'), method: v.method, amount: v.due, reference: v.ref, created_at: v.ts }));
    }
    await run(o.join('\n'));
  }
  const IN = [
    ['Shop / Space Rent', 'Moti Lake Cafe (tenant)', 'Cafe space rent - October', 18000, '2026-10-05', 18000, 'UPI'],
    ['Shop / Space Rent', 'Moti Lake Cafe (tenant)', 'Cafe space rent - November', 18000, '2026-11-05', 18000, 'UPI'],
    ['Shop / Space Rent', 'Moti Lake Cafe (tenant)', 'Cafe space rent - December', 18000, '2026-12-05', 10000, 'UPI'],
    ['Commission & Referral', 'Konkan Trails Tours', 'Tour referral commission - October', 4200, '2026-10-31', 4200, 'UPI'],
    ['Commission & Referral', 'Konkan Trails Tours', 'Tour referral commission - November', 7800, '2026-11-30', 7800, 'UPI'],
    ['Commission & Referral', 'Konkan Trails Tours', 'Tour referral commission - December (to date)', 3500, '2026-12-15', 0, 'UPI'],
    ['Scrap & Other Sales', 'Sawant Scrap Traders', 'Old furniture & scrap sale', 6350, '2026-11-12', 6350, 'CASH'],
    ['Interest Received', null, 'Savings account interest - Q2', 1120, '2026-09-30', 1120, 'UPI'],
  ];
  for (const [cat, who, title, amount, date, got, method] of IN) {
    const status = got <= 0 ? 'PENDING' : got >= amount ? 'PAID' : 'PARTIAL';
    const o = ['DECLARE @n BIGINT;'];
    o.push(ins('income_entries', { lodge_id: LODGE, category_id: incCat[cat], payer_id: who ? payer[who] : null, title, amount, payment_method: method, payment_status: status, amount_received: got, income_date: date, created_by: USERS.accountant, created_at: at(date, 11 * 60), updated_at: at(date, 11 * 60) }));
    o.push('SET @n = SCOPE_IDENTITY();');
    if (got > 0) o.push(ins('income_receipts', { income_id: raw('@n'), amount: got, payment_method: method, reference_number: method === 'UPI' ? digits(12) : null, received_date: date }));
    await run(o.join('\n'));
  }

  // 7. channel manager + housekeeping state + counters + settings
  console.log('finishing…');
  if (!ctx.hasConn) await sqlOnly(ins('channel_connections', { hotel_code: 'PPS', lodge_id: LODGE, is_enabled: false, last_sync_at: at(TODAY, 18 * 60 + 40) }));
  for (const [code, cat, plans] of [['standard', 17, 'standard-ep,standard-cp'], ['deluxe', 18, 'deluxe-ep,deluxe-cp'], ['suite', 19, 'suite-ep,suite-cp']]) await sqlOnly(ins('channel_room_maps', { lodge_id: LODGE, aiosell_room_code: code, category_id: cat, rateplan_codes: plans }));
  const lastOut = {};
  for (const b of bookings) if (b.status === 'CHECKED_OUT') for (const r of b.s.rooms) { const k = `${b.s.co}${hhmm(b.outMin)}`; if (!lastOut[r.id] || k > lastOut[r.id].k) lastOut[r.id] = { k, d: b.s.co, m: b.outMin }; }
  const newHk = ctx.rooms.filter((r) => !ctx.existingHk.includes(Number(r.id)));
  base.createdHk = newHk.map((r) => Number(r.id));
  for (const r of newHk) { const l = lastOut[r.id]; await sqlOnly(ins('housekeeping_rooms', { room_id: Number(r.id), lodge_id: LODGE, last_cleaned_at: l ? at(l.d, Math.min(l.m + 60, NOW_MIN)) : at('2026-12-10', 700), needs_cleaning: false, out_of_order: false })); }
  fs.writeFileSync(BASELINE, JSON.stringify(base, null, 2));

  for (const [m, next] of Object.entries(bseq)) await sqlOnly(`IF EXISTS (SELECT 1 FROM dbo.booking_sequences WHERE lodge_id=${LODGE} AND seq_date='${m}-01') UPDATE dbo.booking_sequences SET next_number=${next} WHERE lodge_id=${LODGE} AND seq_date='${m}-01' ELSE INSERT INTO dbo.booking_sequences (lodge_id,seq_date,next_number) VALUES (${LODGE},'${m}-01',${next});`);
  for (const [d, next] of Object.entries(fnext)) await sqlOnly(`IF EXISTS (SELECT 1 FROM dbo.food_order_counters WHERE lodge_id=${LODGE} AND order_date='${d}') UPDATE dbo.food_order_counters SET next_number=${next} WHERE lodge_id=${LODGE} AND order_date='${d}' ELSE INSERT INTO dbo.food_order_counters (lodge_id,order_date,next_number) VALUES (${LODGE},'${d}',${next});`);
  await sqlOnly(`UPDATE dbo.invoice_series SET next_number=${gstNext} WHERE lodge_id=${LODGE} AND series_type='GST'; UPDATE dbo.invoice_series SET next_number=${foodNext} WHERE lodge_id=${LODGE} AND series_type='FOOD'; UPDATE dbo.invoice_series SET next_number=${advNext} WHERE lodge_id=${LODGE} AND series_type='ADVANCE';`);

  for (const [m, next] of Object.entries(eseq)) await sqlOnly(`IF EXISTS (SELECT 1 FROM dbo.event_sequences WHERE lodge_id=${LODGE} AND seq_date='${m}-01') UPDATE dbo.event_sequences SET next_number=${next} WHERE lodge_id=${LODGE} AND seq_date='${m}-01' ELSE INSERT INTO dbo.event_sequences (lodge_id,seq_date,next_number) VALUES (${LODGE},'${m}-01',${next});`);
  await sqlOnly(`IF EXISTS (SELECT 1 FROM dbo.invoice_series WHERE lodge_id=${LODGE} AND series_type='SERVICE') UPDATE dbo.invoice_series SET next_number=${svcNext} WHERE lodge_id=${LODGE} AND series_type='SERVICE' ELSE INSERT INTO dbo.invoice_series (lodge_id,series_type,prefix,next_number) VALUES (${LODGE},'SERVICE','',${svcNext});`);
  for (const pr of barProds) await sqlOnly(`UPDATE dbo.bar_products SET stock_ml=${pr.bal} WHERE id=${pr.id};`);

  // customer rollups (completed stays only)
  const roll = new Map();
  for (const b of bookings) if (b.status === 'CHECKED_OUT' && b.cust.id) { const c = roll.get(b.cust.id) ?? { n: 0, spend: 0, last: '' }; c.n++; c.spend += b.total; if (b.s.co > c.last) c.last = b.s.co; roll.set(b.cust.id, c); }
  for (const [id, c] of roll) await sqlOnly(`UPDATE dbo.customers SET total_stays=${c.n}, total_room_spend=${c.spend}, last_stay_date='${c.last}', tags=${c.n > 1 ? "N'Repeat guest'" : 'NULL'} WHERE id=${id};`);

  // AI credit = what the scans used + a healthy balance so a live demo scan still works; channel manager visible
  await sqlOnly(`UPDATE dbo.lodge_settings SET channel_manager=1, ai_scan_credits=(SELECT ISNULL(SUM(CAST(ISNULL(input_tokens,0) AS BIGINT)+ISNULL(output_tokens,0)),0) FROM dbo.ai_scan_log WHERE lodge_id=${LODGE} AND status='OK') + 80000, updated_at=SYSDATETIMEOFFSET() WHERE lodge_id=${LODGE};`);
  console.log('Done. Baseline saved to scripts/_demo-baseline.json (use --undo to remove).');
  process.exit(0);
}

main().catch((e) => { console.error(e); process.exit(1); });
