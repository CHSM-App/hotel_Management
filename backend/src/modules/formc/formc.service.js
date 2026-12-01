const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');

// field -> [column, sql type]. One table drives the insert, the read and the camelCase
// mapping, so adding a Form C field is one line here plus the column.
const FIELDS = {
  nationality: ['nationality', sql.NVarChar],
  dateOfBirth: ['date_of_birth', sql.Date],
  gender: ['gender', sql.NVarChar],
  homeAddress: ['home_address', sql.NVarChar],
  passportNo: ['passport_no', sql.NVarChar],
  passportIssuePlace: ['passport_issue_place', sql.NVarChar],
  passportIssueDate: ['passport_issue_date', sql.Date],
  passportExpiry: ['passport_expiry', sql.Date],
  visaNo: ['visa_no', sql.NVarChar],
  visaType: ['visa_type', sql.NVarChar],
  visaIssuePlace: ['visa_issue_place', sql.NVarChar],
  visaIssueDate: ['visa_issue_date', sql.Date],
  visaExpiry: ['visa_expiry', sql.Date],
  arrivedFrom: ['arrived_from', sql.NVarChar],
  arrivalDateIndia: ['arrival_date_india', sql.Date],
  arrivalPort: ['arrival_port', sql.NVarChar],
  nextDestination: ['next_destination', sql.NVarChar],
  purposeOfVisit: ['purpose_of_visit', sql.NVarChar],
};

const ymd = (d) => (d instanceof Date ? d.toISOString().slice(0, 10) : d ?? null);

function mapRow(r) {
  const out = { id: Number(r.id), bookingGuestId: r.booking_guest_id == null ? null : Number(r.booking_guest_id) };
  for (const [key, [col, type]] of Object.entries(FIELDS)) out[key] = type === sql.Date ? ymd(r[col]) : r[col] ?? null;
  return out;
}

async function assertBooking(pool, lodgeId, bookingId) {
  const r = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('b', sql.BigInt, bookingId)
    .query('SELECT id FROM dbo.bookings WHERE id = @b AND lodge_id = @lodgeId');
  if (!r.recordset.length) throw new ApiError('Booking not found.', 404);
}

async function listForBooking(lodgeId, bookingId) {
  const pool = await getPool();
  await assertBooking(pool, lodgeId, bookingId);
  const r = await pool
    .request()
    .input('b', sql.BigInt, bookingId)
    .query('SELECT * FROM dbo.guest_foreign_details WHERE booking_id = @b ORDER BY id');
  return r.recordset.map(mapRow);
}

// The desk sends the whole list; it replaces what is on file (same wholesale rule as
// vehicles). Entries naming a guest that is not on this booking are rejected.
async function replaceForBooking(lodgeId, bookingId, entries) {
  const pool = await getPool();
  await assertBooking(pool, lodgeId, bookingId);
  const gr = await pool
    .request()
    .input('b', sql.BigInt, bookingId)
    .query('SELECT id FROM dbo.booking_guests WHERE booking_id = @b');
  const valid = new Set(gr.recordset.map((g) => Number(g.id)));
  for (const e of entries) {
    if (e.bookingGuestId != null && !valid.has(e.bookingGuestId)) {
      throw new ApiError('That guest is not on this booking.', 400);
    }
  }

  const cols = Object.values(FIELDS).map(([c]) => c).join(', ');
  const vals = Object.keys(FIELDS).map((k) => `@${k}`).join(', ');
  const tx = new sql.Transaction(pool);
  await tx.begin();
  try {
    await new sql.Request(tx)
      .input('b', sql.BigInt, bookingId)
      .query('DELETE FROM dbo.guest_foreign_details WHERE booking_id = @b');
    for (const e of entries) {
      const req = new sql.Request(tx)
        .input('l', sql.BigInt, lodgeId)
        .input('b', sql.BigInt, bookingId)
        .input('g', sql.BigInt, e.bookingGuestId ?? null);
      for (const [key, [, type]] of Object.entries(FIELDS)) req.input(key, type, e[key] ?? null);
      await req.query(
        `INSERT INTO dbo.guest_foreign_details (lodge_id, booking_id, booking_guest_id, ${cols}) VALUES (@l, @b, @g, ${vals})`
      );
    }
    await tx.commit();
  } catch (err) {
    await tx.rollback();
    throw err;
  }
  return listForBooking(lodgeId, bookingId);
}

// One row per foreign guest whose stay overlaps the range: what the Form C export needs.
async function getFormCReport(lodgeId, fromDate, toDate) {
  const pool = await getPool();
  const r = await pool
    .request()
    .input('l', sql.BigInt, lodgeId)
    .input('f', sql.Date, fromDate)
    .input('t', sql.Date, toDate)
    .query(`
      SELECT d.*, b.booking_number, b.check_in_date, b.check_out_date,
             b.actual_check_in_at, b.actual_check_out_at, b.status,
             COALESCE(g.guest_name, b.guest_name) AS guest_name,
             COALESCE(g.guest_phone, b.guest_phone) AS guest_phone,
             (SELECT TOP 1 rm.room_number FROM dbo.booking_rooms br
                JOIN dbo.rooms rm ON rm.id = br.room_id
               WHERE br.booking_id = b.id ORDER BY br.id) AS room_number
      FROM dbo.guest_foreign_details d
      JOIN dbo.bookings b ON b.id = d.booking_id
      LEFT JOIN dbo.booking_guests g ON g.id = d.booking_guest_id
      WHERE d.lodge_id = @l AND b.status <> 'CANCELLED'
        AND b.check_in_date <= @t AND (b.check_out_date IS NULL OR b.check_out_date >= @f)
      ORDER BY b.check_in_date, d.id
    `);
  const lr = await pool
    .request()
    .input('l', sql.BigInt, lodgeId)
    .query('SELECT name, address, state FROM dbo.lodges WHERE id = @l');
  return {
    lodge: lr.recordset[0] ?? null,
    rows: r.recordset.map((x) => ({
      ...mapRow(x),
      bookingNumber: x.booking_number,
      guestName: x.guest_name,
      guestPhone: x.guest_phone,
      roomNumber: x.room_number ?? null,
      checkInDate: ymd(x.check_in_date),
      checkOutDate: ymd(x.check_out_date),
      checkedInAt: x.actual_check_in_at,
      checkedOutAt: x.actual_check_out_at,
      status: x.status,
    })),
  };
}

module.exports = { FIELDS, listForBooking, replaceForBooking, getFormCReport };
