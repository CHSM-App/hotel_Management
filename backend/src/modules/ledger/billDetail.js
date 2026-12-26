// Everything behind one Sales & revenue ledger bill, in one response: the stay or
// function, the bill's lines and tax, and every payment with its date, mode and
// amount. Read-only and held to the caller's lodge. Guest phone, address and ID
// proof are deliberately left out: the Accounts permission is not the Guests one.
const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');
const { toIsoDate, istDay } = require('../accounts/accounts.logic');

const METHOD = {
  CASH: 'Cash', UPI: 'UPI', CARD: 'Card', CHEQUE: 'Cheque', BANK_TRANSFER: 'Bank transfer', WALLET: 'Wallet', OTHER: 'Other',
};
const method = (m) => (m ? METHOD[m] || m[0] + m.slice(1).toLowerCase().replace(/_/g, ' ') : '');
const word = (v) => (v ? v[0] + String(v).slice(1).toLowerCase().replace(/_/g, ' ') : '');
const n = (v) => Number(v) || 0;
const r2 = (v) => Math.round(n(v) * 100) / 100;
const short = (d) => new Date(`${toIsoDate(d)}T00:00:00Z`).toLocaleDateString('en-GB', { day: '2-digit', month: 'short', timeZone: 'UTC' });
const nights = (a, b) => {
  const d = Math.round((Date.parse(toIsoDate(b)) - Date.parse(toIsoDate(a))) / 86400000);
  return d > 0 ? d : 0;
};

const iso = (d) => (d ? d.toISOString() : '');
const json = (v) => { try { return v ? JSON.parse(v) : null; } catch { return null; } };
// Extra charges are stored as JSON [{label, amount}] (older rows may hold a bare number).
const extras = (v) => {
  const j = json(v);
  if (Array.isArray(j)) return j.map((x) => ({ label: x.label || 'Extra charge', amount: r2(x.amount) })).filter((x) => x.amount);
  return n(v) > 0 ? [{ label: 'Extra charges', amount: r2(v) }] : [];
};
const NAME = { ROOM: 'Room', RESTAURANT: 'Restaurant', EVENT: 'Event', OTHER: 'Services', BAR: 'Bar' };

// Bar lines, flat (for the bill) and grouped by the order they were rung up on.
function groupBar(rows) {
  const flat = [];
  const orders = [];
  for (const d of rows) {
    const line = { onRoomBill: !!d.on_room_bill, name: d.item_name, portion: d.size_label || '', qty: n(d.quantity), unit: n(d.unit_price), amount: r2(d.line_total) };
    flat.push(line);
    let o = orders.find((x) => x.id === d.order_id);
    if (!o) {
      o = {
        id: d.order_id, no: d.order_number, placed: iso(d.created_at), onRoomBill: !!d.on_room_bill, guest: d.guest_name || '',
        where: d.table_label ? `Table ${d.table_label}` : d.room_number ? `Room ${d.room_number}` : word(d.source || 'COUNTER'), items: [],
      };
      orders.push(o);
    }
    o.items.push(line);
  }
  return { rows: flat, orders };
}

// `stream` is the ledger entry's own section of the bill (ROOM / RESTAURANT / EVENT /
// OTHER / BAR): only that section's facts are returned, plus the payments.
async function invoice(q, id, stream) {
  const [i] = await q('SELECT i.*, u.name AS billed_by FROM dbo.invoices i LEFT JOIN dbo.users u ON u.id = i.created_by WHERE i.id = @id AND i.lodge_id = @lodgeId', { id });
  if (!i) return null;
  const want = (...s) => !stream || s.includes(stream);

  const stay = i.booking_id
    ? (await q(
      `SELECT b.booking_number, b.guest_name, b.num_guests, b.num_children, b.status, b.check_in_date, b.check_out_date,
              b.actual_check_in_at, b.actual_check_out_at, b.total_price, b.advance_amount, b.meal_plan,
              b.source, b.channel, b.external_booking_id, b.created_at, b.refund_amount, b.cancellation_charge, b.cancel_reason, b.discount_amount
       FROM dbo.bookings b WHERE b.id = @bid AND b.lodge_id = @lodgeId`,
      { bid: i.booking_id }
    ))[0]
    : null;
  const rooms = want('ROOM') && i.booking_id
    ? await q(
      `SELECT r.room_number, r.floor, r.bed_size, r.bathroom_type, r.max_occupancy, c.name AS category,
              br.check_in_date, br.check_out_date, br.total_price, br.late_checkout_charge, br.late_checkout_minutes,
              br.discount_amount, br.rate_snapshot, br.nightly_breakdown, br.actual_check_in_at, br.actual_check_out_at
       FROM dbo.booking_rooms br JOIN dbo.rooms r ON r.id = br.room_id
       LEFT JOIN dbo.room_categories c ON c.id = r.category_id
       WHERE br.booking_id = @bid AND br.status <> 'CANCELLED' ORDER BY br.id`,
      { bid: i.booking_id }
    )
    : [];
  const event = want('EVENT') && i.event_booking_id
    ? (await q(
      `SELECT eb.event_number, eb.title, eb.event_type, eb.organiser_name, eb.start_at, eb.end_at, eb.slot, eb.status,
              eb.expected_pax, eb.guaranteed_pax, eb.final_pax, eb.venue_charge, eb.per_plate_rate, eb.catering_amount,
              eb.addons_total, eb.discount_amount, eb.discount_reason, eb.total_amount, eb.pricing_breakdown, eb.advance_amount,
              eb.menu_notes, eb.setup_notes, eb.schedule_notes, eb.rooms_required, eb.rooms_count, eb.rate_type, eb.rate_label,
              ev.name AS venue, ev.capacity_pax
       FROM dbo.event_bookings eb LEFT JOIN dbo.event_venues ev ON ev.id = eb.venue_id
       WHERE eb.id = @eid AND eb.lodge_id = @lodgeId`,
      { eid: i.event_booking_id }
    ))[0]
    : null;

  const [food, drinks, services, lines, advances] = await Promise.all([
    want('RESTAURANT', 'EVENT')
      ? q(
        `SELECT o.id AS order_id, o.order_number, o.placed_at, o.delivered_at, o.is_parcel, o.guest_name, o.discount_amount, o.source, o.on_room_bill,
                t.label AS table_label, rm.room_number, fi.item_name, fi.portion_label, fi.unit_price, fi.quantity, fi.line_total
         FROM dbo.food_orders o JOIN dbo.food_order_items fi ON fi.order_id = o.id
         LEFT JOIN dbo.dining_tables t ON t.id = o.table_id LEFT JOIN dbo.rooms rm ON rm.id = o.room_id
         WHERE o.lodge_id = @lodgeId AND (o.invoice_id = @id OR o.voided_invoice_id = @id) AND o.status <> 'CANCELLED'
         ORDER BY o.id, fi.id`,
        { id }
      )
      : [],
    want('BAR')
      ? q(
        `SELECT o.id AS order_id, o.order_number, o.source, o.guest_name, o.created_at, o.on_room_bill, t.label AS table_label, rm.room_number,
                bi.item_name, bi.size_label, bi.unit_price, bi.quantity, bi.line_total
         FROM dbo.bar_orders o JOIN dbo.bar_order_items bi ON bi.order_id = o.id
         LEFT JOIN dbo.dining_tables t ON t.id = o.table_id LEFT JOIN dbo.rooms rm ON rm.id = o.room_id
         WHERE o.lodge_id = @lodgeId AND o.invoice_id = @id AND bi.is_cancelled = 0 ORDER BY o.id, bi.id`,
        { id }
      )
      : [],
    want('OTHER', 'EVENT')
      ? q(
        `SELECT su.service_name, su.unit_label, su.unit_price, su.gst_rate_percent, su.quantity, su.line_total, su.guest_name,
                su.note, su.started_at, su.completed_at, su.token_number, su.on_room_bill, rm.room_number
         FROM dbo.service_usages su LEFT JOIN dbo.rooms rm ON rm.id = su.room_id
         WHERE su.lodge_id = @lodgeId AND (su.invoice_id = @id OR su.voided_invoice_id = @id) ORDER BY su.id`,
        { id }
      )
      : [],
    q('SELECT method, amount, reference, created_at FROM dbo.payment_lines WHERE invoice_id = @id AND lodge_id = @lodgeId ORDER BY id', { id }),
    q(
      `SELECT id, receipt_number, amount_received, payment_method, payment_reference, created_at
       FROM dbo.advance_receipts
       WHERE lodge_id = @lodgeId AND status = 'ISSUED'
         AND ((booking_id IS NOT NULL AND booking_id = @bid) OR (event_booking_id IS NOT NULL AND event_booking_id = @eid))
       ORDER BY id`,
      { bid: i.booking_id || 0, eid: i.event_booking_id || 0 }
    ),
  ]);

  const roomRows = rooms.map((r) => ({
    room: r.room_number, category: r.category || '', floor: r.floor == null ? '' : String(r.floor), bedSize: r.bed_size || '',
    bathroom: r.bathroom_type || '', maxOccupancy: n(r.max_occupancy), from: toIsoDate(r.check_in_date), to: toIsoDate(r.check_out_date),
    nights: nights(r.check_in_date, r.check_out_date), rate: n(r.rate_snapshot), discount: n(r.discount_amount),
    lateMinutes: n(r.late_checkout_minutes), lateCharge: n(r.late_checkout_charge), amount: r2(n(r.total_price) + n(r.late_checkout_charge)),
    actualIn: iso(r.actual_check_in_at), actualOut: iso(r.actual_check_out_at),
    perNight: (json(r.nightly_breakdown) || []).map((x) => ({ date: x.date, total: n(x.total), lines: (x.lines || []).map((l) => ({ label: l.label, amount: n(l.amount) })) })),
  }));

  const orders = [];
  for (const f of food) {
    let o = orders.find((x) => x.id === f.order_id);
    if (!o) {
      o = {
        id: f.order_id, no: f.order_number, placed: iso(f.placed_at), delivered: iso(f.delivered_at),
        where: f.table_label ? `Table ${f.table_label}` : f.room_number ? `Room ${f.room_number}` : f.is_parcel ? 'Parcel' : word(f.source),
        guest: f.guest_name || '', discount: n(f.discount_amount), onRoomBill: !!f.on_room_bill, items: [],
      };
      orders.push(o);
    }
    o.items.push({ name: f.item_name, portion: f.portion_label || '', qty: n(f.quantity), unit: n(f.unit_price), amount: r2(f.line_total) });
  }
  const serviceRows = services.map((s) => ({
    name: s.service_name, unit: s.unit_label || '', unitPrice: n(s.unit_price), gst: n(s.gst_rate_percent), qty: n(s.quantity), amount: r2(s.line_total),
    onRoomBill: !!s.on_room_bill, where: s.room_number ? `Room ${s.room_number}` : '', guest: s.guest_name || '', note: s.note || '', token: s.token_number || '',
    from: iso(s.started_at), to: iso(s.completed_at),
  }));
  const { rows: barRows, orders: barOrders } = groupBar(drinks);

  const items = [
    ...roomRows.map((r) => ({ group: 'Room', name: `Room ${r.room}${r.category ? ` · ${r.category}` : ''}`, note: `${short(r.from)} → ${short(r.to)} · ${r.nights} night(s)`, amount: r.amount })),
    ...(event ? ((json(event.pricing_breakdown) || {}).lines || []).map((l) => ({ group: 'Event', name: l.label, note: l.note || '', amount: n(l.amount) })) : []),
    ...orders.flatMap((o) => o.items.map((x) => ({ group: 'Restaurant', name: `${x.name}${x.portion ? ` (${x.portion})` : ''}`, qty: x.qty, note: `Order ${o.no} · ${o.where}`, amount: x.amount }))),
    ...barRows.map((d) => ({ group: 'Bar', name: `${d.name}${d.portion ? ` (${d.portion})` : ''}`, qty: d.qty, amount: d.amount })),
    ...serviceRows.map((x) => ({ group: 'Services', name: x.name, qty: x.qty, note: x.where, amount: x.amount })),
    ...(!stream || stream === 'OTHER' ? extras(i.extra_charges).map((x) => ({ group: 'Extra charges', name: x.label, amount: x.amount })) : []),
  ];

  const payments = [
    ...advances.map((a) => ({ kind: 'Advance', receiptId: Number(a.id), date: istDay(a.created_at), method: method(a.payment_method), reference: a.payment_reference || '', doc: a.receipt_number, amount: r2(a.amount_received) })),
    ...(lines.length
      ? lines.map((p) => ({ kind: 'Payment', date: istDay(p.created_at), method: method(p.method), reference: p.reference || '', doc: i.invoice_number, amount: r2(p.amount) }))
      : n(i.balance_collected) > 0
        ? [{ kind: 'Payment', date: istDay(i.created_at), method: method(i.balance_payment_method), reference: '', doc: i.invoice_number, amount: r2(i.balance_collected) }]
        : []),
  ];

  const pb = event ? json(event.pricing_breakdown) : null;
  return {
    kind: 'INVOICE',
    stream: stream || '',
    streamName: NAME[stream] || '',
    bill: {
      no: i.invoice_number, date: istDay(i.created_at), status: i.status, customer: i.customer_name || stay?.guest_name || '',
      side: i.billing_side === 'NON_GST' ? 'Non-GST bill' : 'GST bill',
      roomSubtotal: n(i.room_subtotal), foodSubtotal: n(i.food_subtotal), serviceSubtotal: n(i.service_subtotal), barSubtotal: n(i.bar_subtotal),
      discount: n(i.discount_amount), discountPercent: n(i.discount_percent), foodDiscount: n(i.food_discount_amount), barDiscount: n(i.bar_discount_amount), discountReason: i.discount_reason || '', extraLines: extras(i.extra_charges), extraCharges: extras(i.extra_charges).reduce((t, x) => t + x.amount, 0), billedBy: i.billed_by || '', lateCheckout: n(i.late_checkout_charge),
      cgst: n(i.cgst_amount) + n(i.food_cgst_amount) + n(i.service_cgst_amount), sgst: n(i.sgst_amount) + n(i.food_sgst_amount) + n(i.service_sgst_amount),
      roundOff: n(i.round_off), total: n(i.total_amount), advancePaid: n(i.advance_paid), credit: n(i.credit_amount),
      voidReason: i.status === 'VOID' ? i.void_reason || '' : '',
    },
    stay: stay && {
      bookingNo: stay.booking_number, guest: stay.guest_name, guests: n(stay.num_guests), children: n(stay.num_children),
      status: stay.status, checkIn: toIsoDate(stay.check_in_date), checkOut: toIsoDate(stay.check_out_date),
      nights: nights(stay.check_in_date, stay.check_out_date), actualIn: iso(stay.actual_check_in_at), actualOut: iso(stay.actual_check_out_at),
      bookedOn: istDay(stay.created_at), via: stay.source === 'OTA' ? stay.channel || 'OTA' : 'Direct', extId: stay.external_booking_id || '',
      mealPlan: stay.meal_plan || '', roomTotal: n(stay.total_price), advance: n(stay.advance_amount), discount: n(stay.discount_amount),
      refund: n(stay.refund_amount), cancelCharge: n(stay.cancellation_charge), cancelReason: stay.cancel_reason || '',
    },
    rooms: roomRows,
    event: event && {
      no: event.event_number || '', title: event.title, type: event.event_type, status: event.status, organiser: event.organiser_name,
      venue: event.venue || '', capacity: n(event.capacity_pax), slot: event.slot || '', start: iso(event.start_at), end: iso(event.end_at),
      expected: n(event.expected_pax), guaranteed: n(event.guaranteed_pax), final: n(event.final_pax),
      rateType: event.rate_label || event.rate_type || '', venueCharge: n(event.venue_charge), perPlate: n(event.per_plate_rate),
      catering: n(event.catering_amount), addons: n(event.addons_total), discount: n(event.discount_amount), discountReason: event.discount_reason || '',
      total: n(event.total_amount), advance: n(event.advance_amount), rooms: event.rooms_required ? n(event.rooms_count) : 0,
      menuNotes: event.menu_notes || '', setupNotes: event.setup_notes || '', scheduleNotes: event.schedule_notes || '',
      lines: ((pb && pb.lines) || []).map((l) => ({ label: l.label, note: l.note || '', amount: n(l.amount) })),
    },
    orders,
    services: serviceRows,
    bar: barRows,
    barOrders,
    items,
    payments,
  };
}

async function barBill(q, id) {
  const [b] = await q(
    `SELECT bb.bill_seq, bb.bill_date, bb.subtotal, bb.food_subtotal, bb.tax_percent, bb.tax_amount, bb.food_tax_amount, bb.total, bb.customer_name,
            bb.discount_amount, bb.credit_amount, bb.voided_at, bb.created_at, bb.extra_charges, u.name AS billed_by
     FROM dbo.bar_bills bb LEFT JOIN dbo.users u ON u.id = bb.created_by WHERE bb.id = @id AND bb.lodge_id = @lodgeId`,
    { id }
  );
  if (!b) return null;
  const [drinks, dishes, pays] = await Promise.all([
    q(
      `SELECT o.id AS order_id, o.order_number, o.source, o.guest_name, o.created_at, t.label AS table_label, rm.room_number,
              i.item_name, i.size_label, i.unit_price, i.quantity, i.line_total
       FROM dbo.bar_order_items i JOIN dbo.bar_orders o ON o.id = i.order_id
       LEFT JOIN dbo.dining_tables t ON t.id = o.table_id LEFT JOIN dbo.rooms rm ON rm.id = o.room_id
       WHERE o.lodge_id = @lodgeId AND o.bill_id = @id AND i.is_cancelled = 0 ORDER BY o.id, i.id`,
      { id }
    ),
    q(
      `SELECT fi.item_name, fi.portion_label, fi.unit_price, SUM(fi.quantity) AS quantity, SUM(fi.line_total) AS line_total
       FROM dbo.food_order_items fi JOIN dbo.food_orders fo ON fo.id = fi.order_id
       JOIN dbo.bar_orders o ON o.id = fo.bar_order_id
       WHERE o.lodge_id = @lodgeId AND fo.lodge_id = @lodgeId AND o.bill_id = @id AND fo.status <> 'CANCELLED'
       GROUP BY fi.item_name, fi.portion_label, fi.unit_price ORDER BY fi.item_name`,
      { id }
    ),
    q(
      `SELECT p.method, p.amount, p.reference FROM dbo.bar_bill_payments p JOIN dbo.bar_bills bb ON bb.id = p.bill_id
       WHERE p.bill_id = @id AND bb.lodge_id = @lodgeId ORDER BY p.id`,
      { id }
    ),
  ]);
  const date = toIsoDate(b.bill_date);
  const { rows: bar, orders: barOrders } = groupBar(drinks);
  const dishRows = dishes.map((d) => ({ name: d.item_name, portion: d.portion_label || '', qty: n(d.quantity), unit: n(d.unit_price), amount: r2(d.line_total) }));
  const extraLines = extras(b.extra_charges);
  return {
    kind: 'BAR_BILL',
    stream: 'BAR',
    streamName: 'Bar',
    bill: {
      no: `Bar #${b.bill_seq}`, date, status: b.voided_at ? 'VOID' : 'ISSUED', customer: b.customer_name || '', side: 'Bar counter bill',
      roomSubtotal: 0, foodSubtotal: n(b.food_subtotal), barSubtotal: r2(n(b.subtotal) - n(b.food_subtotal)), serviceSubtotal: 0,
      discount: n(b.discount_amount), cgst: r2(n(b.food_tax_amount) / 2), sgst: r2(n(b.food_tax_amount) - r2(n(b.food_tax_amount) / 2)),
      taxPercent: n(b.tax_percent), barTax: n(b.tax_amount), extraLines, extraCharges: extraLines.reduce((t, x) => t + x.amount, 0),
      roundOff: 0, total: n(b.total), advancePaid: 0, credit: n(b.credit_amount), voidReason: '', billedBy: b.billed_by || '', at: iso(b.created_at),
    },
    stay: null,
    event: null,
    rooms: [],
    orders: [],
    services: [],
    bar,
    barOrders,
    dishes: dishRows,
    items: [
      ...bar.map((d) => ({ group: 'Bar', name: `${d.name}${d.portion ? ` (${d.portion})` : ''}`, qty: d.qty, amount: d.amount })),
      ...dishRows.map((d) => ({ group: 'Restaurant', name: d.name, qty: d.qty, amount: d.amount })),
      ...extraLines.map((x) => ({ group: 'Extra charges', name: x.label, amount: x.amount })),
    ],
    payments: pays.map((p) => ({ kind: 'Payment', date, method: method(p.method), reference: p.reference || '', doc: `Bar #${b.bill_seq}`, amount: r2(p.amount) })),
  };
}

async function billDetail(lodgeId, type, id, stream) {
  const loader = { INVOICE: invoice, BAR_BILL: barBill }[type];
  if (!loader || !Number.isFinite(id)) throw new ApiError('That bill type is not supported.', 400);
  const pool = await getPool();
  const q = async (query, params = {}) => {
    const request = pool.request().input('lodgeId', sql.BigInt, lodgeId);
    for (const [name, value] of Object.entries(params)) request.input(name, sql.BigInt, value);
    return (await request.query(query)).recordset;
  };
  const out = await loader(q, id, stream);
  if (!out) throw new ApiError('That bill was not found.', 404);
  return out;
}

module.exports = { billDetail };
