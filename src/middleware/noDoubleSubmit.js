// A double tap or a resent form must not record the same money twice. The same
// person sending the exact same entry again while the first is running, or
// within a short window of it succeeding, is refused out loud (never silently
// swallowed: two identical payments can be real, a minute apart).
// ponytail: in memory, per process, like middleware/idempotency.js; a database
// key if the app ever runs as several processes.
const crypto = require('crypto');

const WINDOW_MS = 30 * 1000;
const seen = new Map(); // fingerprint -> expiry (Infinity while running)

function noDoubleSubmit(req, res, next) {
  const now = Date.now();
  for (const [key, expires] of seen) {
    if (expires <= now) seen.delete(key);
  }
  const file = req.file ? `${req.file.originalname}:${req.file.size}` : '';
  const key = crypto
    .createHash('sha256')
    .update(JSON.stringify([req.user?.lodgeId, req.user?.id, req.method, req.originalUrl, req.body, file]))
    .digest('hex');
  if (seen.has(key)) {
    return res.status(409).json({
      success: false,
      error: 'This exact entry was just sent. Check the list; if you really mean to add it again, wait half a minute.',
      code: 'DUPLICATE',
    });
  }
  seen.set(key, Infinity);
  let finished = false;
  res.on('finish', () => {
    finished = true;
    if (res.statusCode >= 200 && res.statusCode < 300) seen.set(key, Date.now() + WINDOW_MS);
    else seen.delete(key);
  });
  res.on('close', () => {
    if (!finished) seen.delete(key);
  });
  return next();
}

module.exports = { noDoubleSubmit, _seen: seen };
