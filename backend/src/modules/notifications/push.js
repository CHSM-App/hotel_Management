const { getPool, sql } = require('../../config/connection');
const { getMessaging } = require('../../config/firebase');
const { logger } = require('../../config/logger');

// The app's own push notifications (Firebase Cloud Messaging) — staff phones,
// not guests; guests get WhatsApp. Best-effort like every notifier here: the
// business action has already committed, so this never throws.

async function registerToken(lodgeId, userId, token, platform) {
  const pool = await getPool();
  await pool
    .request()
    .input('lodgeId', sql.BigInt, lodgeId)
    .input('userId', sql.BigInt, userId)
    .input('token', sql.NVarChar(512), token)
    .input('platform', sql.NVarChar(10), platform)
    .query(`
      UPDATE dbo.device_tokens SET lodge_id = @lodgeId, user_id = @userId, platform = @platform, updated_at = SYSDATETIMEOFFSET() WHERE token = @token;
      IF @@ROWCOUNT = 0
        INSERT INTO dbo.device_tokens (lodge_id, user_id, token, platform) VALUES (@lodgeId, @userId, @token, @platform);
    `);
}

async function removeToken(userId, token) {
  const pool = await getPool();
  await pool
    .request()
    .input('userId', sql.BigInt, userId)
    .input('token', sql.NVarChar(512), token)
    .query('DELETE FROM dbo.device_tokens WHERE token = @token AND user_id = @userId');
}

// roles: optional list of users.role values to limit the audience; omit for
// everyone in the lodge. data.route is what the app opens when tapped.
async function notify(lodgeId, { title, body, data = {}, roles = null }) {
  try {
    const fcm = getMessaging();
    if (!fcm) return;
    const pool = await getPool();
    const req = pool.request().input('lodgeId', sql.BigInt, lodgeId);
    let roleSql = '';
    if (roles?.length) {
      roleSql = `AND u.role IN (${roles.map((r, i) => (req.input(`r${i}`, sql.NVarChar(20), r), `@r${i}`)).join(',')})`;
    }
    const { recordset } = await req.query(
      `SELECT t.token FROM dbo.device_tokens t JOIN dbo.users u ON u.id = t.user_id
       WHERE t.lodge_id = @lodgeId AND u.is_active = 1 ${roleSql}`
    );
    const tokens = recordset.map((r) => r.token);
    if (!tokens.length) return;

    const res = await fcm.sendEachForMulticast({
      tokens,
      notification: { title, body },
      data: Object.fromEntries(Object.entries(data).map(([k, v]) => [k, String(v)])),
      android: { priority: 'high', notification: { channelId: 'high_importance' } },
    });

    // Drop tokens FCM says are gone (app uninstalled / token rotated).
    const dead = tokens.filter((_, i) =>
      ['messaging/registration-token-not-registered', 'messaging/invalid-registration-token'].includes(res.responses[i].error?.code)
    );
    for (const token of dead) {
      await pool.request().input('lodgeId', sql.BigInt, lodgeId).input('token', sql.NVarChar(512), token).query('DELETE FROM dbo.device_tokens WHERE token = @token AND lodge_id = @lodgeId');
    }
  } catch (err) {
    logger.error({ err, lodgeId }, 'push notify failed');
  }
}

module.exports = { registerToken, removeToken, notify };
