// Per-lodge switches that live in dbo.lodge_settings (one row per lodge). The
// older flags (has_rooms, can_edit_billed_stays, ...) stay on dbo.lodges.
//
// Reading costs no extra round trip: add SETTINGS_COLS to the SELECT and
// SETTINGS_JOIN to the FROM of a lodge query that already runs, aliased `l`.
// A lodge with no settings row still gets the defaults (ISNULL below).
const { getPool, sql } = require('./connection');

// Column -> default. The defaults equal how the app behaved before the table
// existed, so an untouched lodge behaves exactly as before.
const SETTING_DEFAULTS = {
  wa_auto_bill: 1,
  wa_auto_receipt: 0,
  wa_auto_booking: 1,
  wa_auto_walkin: 1,
  wa_auto_cancel: 1,
  // AI ID-card scan (paid per image) — off until VengurlaTech enables it.
  ai_id_scan: 0,
  // Online bookings through Aiosell: off until Vengurla Tech switches it on.
  channel_manager: 0,
};

// API (camelCase) name -> column. The whitelist for anything written.
const SETTING_FIELDS = {
  waAutoBill: 'wa_auto_bill',
  waAutoReceipt: 'wa_auto_receipt',
  waAutoBooking: 'wa_auto_booking',
  waAutoWalkin: 'wa_auto_walkin',
  waAutoCancel: 'wa_auto_cancel',
  aiIdScan: 'ai_id_scan',
  channelManager: 'channel_manager',
};

const SETTINGS_JOIN = 'LEFT JOIN dbo.lodge_settings ls ON ls.lodge_id = l.id';
// ai_scan_credits is a number (Claude tokens granted), not a switch, so it sits
// outside SETTING_DEFAULTS / SETTING_FIELDS and is read and written on its own.
const SETTINGS_COLS =
  Object.entries(SETTING_DEFAULTS)
    .map(([col, d]) => `ISNULL(ls.${col}, ${d}) AS ${col}`)
    .join(', ') + ', ISNULL(ls.ai_scan_credits, 0) AS ai_scan_credits';

// A flag off a row that carries the settings columns. A missing value (row from
// a query that did not join, or a test double) falls back to the default.
function settingOn(row, col) {
  const v = row?.[col];
  return v == null ? !!SETTING_DEFAULTS[col] : !!v;
}

// Row -> { waAutoBill: true, ... } for the API.
function settingsFromRow(row) {
  const out = {};
  for (const [field, col] of Object.entries(SETTING_FIELDS)) out[field] = settingOn(row, col);
  out.aiScanCredits = Number(row?.ai_scan_credits) || 0;
  return out;
}

// Creates the row if missing, then applies only the fields given. `runner` is a
// pool or a transaction.
async function saveSettings(runner, lodgeId, patch = {}) {
  const sets = [];
  const req = runner.request().input('lodgeId', sql.BigInt, lodgeId);
  for (const [field, col] of Object.entries(SETTING_FIELDS)) {
    if (patch[field] === undefined) continue;
    req.input(col, sql.Bit, patch[field] ? 1 : 0);
    sets.push(`${col} = @${col}`);
  }
  // The admin sets the balance the hotel should have left, so the stored total
  // is the tokens already used plus that balance.
  if (patch.aiScanBalance !== undefined) {
    req.input('ai_scan_balance', sql.BigInt, patch.aiScanBalance);
    sets.push(`ai_scan_credits = @ai_scan_balance + (SELECT ISNULL(SUM(CAST(ISNULL(input_tokens, 0) AS BIGINT) + ISNULL(output_tokens, 0)), 0)
      FROM dbo.ai_scan_log WHERE lodge_id = @lodgeId AND status = 'OK')`);
  }
  await req.query(`
    IF NOT EXISTS (SELECT 1 FROM dbo.lodge_settings WHERE lodge_id = @lodgeId)
      INSERT INTO dbo.lodge_settings (lodge_id) VALUES (@lodgeId);
    ${sets.length ? `UPDATE dbo.lodge_settings SET ${sets.join(', ')}, updated_at = SYSDATETIMEOFFSET() WHERE lodge_id = @lodgeId;` : ''}
  `);
}

// Standalone read, for owner screens that need only the settings.
async function getSettings(lodgeId) {
  const pool = await getPool();
  const { recordset } = await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query(`SELECT ${SETTINGS_COLS} FROM dbo.lodges l ${SETTINGS_JOIN} WHERE l.id = @lodgeId`);
  return settingsFromRow(recordset[0]);
}

// Claude tokens (input + output) this lodge has spent on AI ID scans, ever.
// Failed scans have no usage, so they cost no credit.
async function getAiScanUsed(runner, lodgeId) {
  const { recordset } = await runner
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .query(`SELECT ISNULL(SUM(CAST(ISNULL(input_tokens, 0) AS BIGINT) + ISNULL(output_tokens, 0)), 0) AS used
            FROM dbo.ai_scan_log WHERE lodge_id = @lodgeId AND status = 'OK'`);
  return Number(recordset[0].used);
}

module.exports = {
  getAiScanUsed,
  SETTING_DEFAULTS,
  SETTING_FIELDS,
  SETTINGS_JOIN,
  SETTINGS_COLS,
  settingOn,
  settingsFromRow,
  saveSettings,
  getSettings,
};
