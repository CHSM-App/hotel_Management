const crypto = require('crypto');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const { getPool, sql } = require('../../config/connection');
const { ApiError } = require('../../middleware/errorHandler');
const loginLockout = require('./loginLockout');
const whatsapp = require('../../config/whatsapp');
const { issueOtp, verifyAndConsumeOtp } = require('../me/otp.service');
const { logger } = require('../../config/logger');

// Its own purpose, separate from the logged-in password-change flow's
// 'password_change' — a code issued for one must never verify the other,
// even though both land in the same table. See migrations/142.
const FORGOT_PASSWORD = 'forgot_password';

// A real bcrypt hash of a value nobody can supply, compared against when the
// identifier matched no account. Its only job is to make the failing path cost
// the same as the succeeding one — see the note in loginWithRoles. Generated at
// cost 10 to match the hashes the app writes, so the timing lines up.
const DUMMY_HASH = '$2b$10$N9qo8uLOickgx2ZMRZoMyeIjZAgcfl7p92ldGxad68LJZdL17lhWy';

async function findUserByIdentifier(identifier) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('identifier', sql.NVarChar, identifier)
    .query(`
      SELECT id, lodge_id, name, email, phone, password_hash, role, is_active
      FROM dbo.users
      WHERE email = @identifier OR phone = @identifier
    `);

  return result.recordset[0];
}

async function findUserById(id) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('id', sql.BigInt, id)
    .query(`
      SELECT id, lodge_id, name, role, is_active
      FROM dbo.users
      WHERE id = @id
    `);

  return result.recordset[0];
}

// Stamped on login, token refresh, and every authenticated request (see
// authenticate.js) — the superadmin panel's "last seen" column. Throttled to
// once every 5 minutes per user via the WHERE clause rather than a separate
// read, so calling this on every API request costs one indexed no-op update
// instead of turning into a write storm.
async function touchLastSeen(userId) {
  const pool = await getPool();
  await pool
    .request()
    .input('userId', sql.BigInt, userId)
    .query(`
      UPDATE dbo.users
      SET last_seen = SYSDATETIMEOFFSET()
      WHERE id = @userId AND (last_seen IS NULL OR last_seen < DATEADD(MINUTE, -5, SYSDATETIMEOFFSET()))
    `);
}

function issueToken(user) {
  const token = jwt.sign(
    { sub: user.id, role: user.role, lodgeId: user.lodge_id ?? null },
    process.env.JWT_SECRET,
    { expiresIn: '8h' }
  );

  return {
    token,
    role: user.role,
    name: user.name,
    lodgeId: user.lodge_id ?? null,
  };
}

async function loginWithRoles({ identifier, password }, isAllowedRole, door) {
  // Checked before the account is looked up, so a locked identifier behaves the
  // same whether or not it names a real account.
  await loginLockout.assertNotLockedOut(identifier, door);

  const user = await findUserByIdentifier(identifier);

  // Same message for "no such account", "wrong password" and "wrong
  // login door" — don't tell an attacker which one it was.
  const rejected = !user || !user.is_active || !isAllowedRole(user.role);

  // The comparison runs even when the account was already rejected, against a
  // dummy hash. Short-circuiting here would leak by timing what the identical
  // error message is careful not to say: bcrypt at cost 10 takes ~100ms, so
  // "no such account" would return almost instantly while a real account with
  // the wrong password would not, and the difference is measurable over a few
  // requests. Doing the work regardless keeps both paths the same shape.
  const hashToCheck = user ? user.password_hash : DUMMY_HASH;
  const passwordMatches = await bcrypt.compare(password, hashToCheck);

  if (rejected || !passwordMatches) {
    // Counted against the identifier as typed, so guessing at an address that
    // does not exist costs the same as guessing at one that does.
    await loginLockout.recordFailure(identifier, door);

    // Re-read rather than assume: this attempt may have been the one that
    // tripped the lock, and the person should be told to stop now rather than
    // discover it on their next try.
    await loginLockout.assertNotLockedOut(identifier, door);

    throw new ApiError('Incorrect phone/email or password.', 401);
  }

  await loginLockout.clearFailures(identifier, door);
  await touchLastSeen(user.id);

  return issueToken(user);
}

// The app's "stay signed in". Opaque and random, so only the database can say
// whether one is good, which is what makes it revocable. Not rotated on use: a
// reply lost on a bad network must not sign the phone out.
const REFRESH_DAYS = 90;
const hashToken = (token) => crypto.createHash('sha256').update(token).digest('hex');

async function createRefreshToken(userId) {
  const token = crypto.randomBytes(32).toString('hex');
  const pool = await getPool();
  await pool
    .request()
    .input('userId', sql.BigInt, userId)
    .input('hash', sql.Char(64), hashToken(token))
    .input('days', sql.Int, REFRESH_DAYS)
    .query(`
      DELETE FROM dbo.refresh_tokens WHERE user_id = @userId AND expires_at <= SYSDATETIMEOFFSET();
      INSERT INTO dbo.refresh_tokens (token_hash, user_id, expires_at)
      VALUES (@hash, @userId, DATEADD(DAY, @days, SYSDATETIMEOFFSET()))
    `);
  return token;
}

// Works after the access token has expired. Each use restarts the 90 days.
async function refreshWithToken(refreshToken) {
  const pool = await getPool();
  const result = await pool
    .request()
    .input('hash', sql.Char(64), hashToken(refreshToken))
    .input('days', sql.Int, REFRESH_DAYS)
    .query(`
      UPDATE dbo.refresh_tokens
      SET expires_at = DATEADD(DAY, @days, SYSDATETIMEOFFSET())
      OUTPUT INSERTED.user_id
      WHERE token_hash = @hash AND expires_at > SYSDATETIMEOFFSET()
    `);
  const row = result.recordset[0];
  if (!row) {
    throw new ApiError('Session expired. Sign in again.', 401);
  }
  // Same account check as the other renewal: a deactivated user gets nothing.
  return refresh({ sub: row.user_id });
}

async function logout(refreshToken) {
  const pool = await getPool();
  await pool
    .request()
    .input('hash', sql.Char(64), hashToken(refreshToken))
    .query('DELETE FROM dbo.refresh_tokens WHERE token_hash = @hash');
}

// Lodge staff only — the public-facing /login page. A lodge role is anything
// that isn't SUPERADMIN, built-in or a lodge's own custom role alike — the
// same rule the frontend's isLodgeUser() checks, so a custom role (Night
// Manager, say) was never excluded here the way a hardcoded list would.
function isLodgeRole(role) {
  return role !== 'SUPERADMIN';
}

async function login(credentials, { staySignedIn = false } = {}) {
  const session = await loginWithRoles(credentials, isLodgeRole, 'STAFF');
  if (staySignedIn) session.refreshToken = await createRefreshToken(jwt.decode(session.token).sub);
  return session;
}

// Forgot-password, reached from the same login page by someone who cannot
// sign in at all — so unlike me.service.js's changePassword, nothing proves
// this is the account owner beyond knowing the phone or email on file.
// Previously that was *all* it took: identifier plus a new password, no
// proof of possession. This now requires the same WhatsApp code the
// logged-in change-password flow does, sent to the account's own phone
// regardless of whether the identifier typed in was that phone or the
// account's email — so knowing an address is never enough on its own.
//
// Same "don't say which part failed" shape as loginWithRoles: whether the
// identifier matched no account or an inactive/wrong-role one, the caller
// sees one generic error either way.

// Step 1: look the account up and send it a code. Takes the same identifier
// shape as login() (phone or email). `isAllowedRole` and `door` are what let
// this same core serve two separate doors below — a lodge-staff one and a
// SUPERADMIN one — without either being reachable through the other's door
// name or lockout budget.
async function sendForgotPasswordOtpFor(identifier, isAllowedRole, door) {
  // Same durable per-identifier lockout the login doors use, on its own
  // "door" name — this is the only check standing between knowing a phone
  // or email and taking over that account, so it gets the same defence a
  // wrong password would.
  await loginLockout.assertNotLockedOut(identifier, door);

  const user = await findUserByIdentifier(identifier);
  if (!user || !user.is_active || !isAllowedRole(user.role)) {
    await loginLockout.recordFailure(identifier, door);
    throw new ApiError('No account found for that phone or email.', 404);
  }

  const phone = whatsapp.normalisePhone(user.phone);
  if (!phone) {
    throw new ApiError('No usable phone number is on file for this account. Ask the owner to update it.', 422);
  }
  // Checked before the code is generated: a code written to the database and
  // never delivered would leave the user waiting for a message that is not
  // coming, with no way to tell that from a slow one.
  if (!whatsapp.isConfigured()) {
    throw new ApiError('WhatsApp is not configured on this server, so codes cannot be sent.', 503);
  }

  const { otp, expiresAt } = await issueOtp({ userId: user.id, phone, purpose: FORGOT_PASSWORD });

  try {
    await whatsapp.sendOtp(phone, otp);
  } catch (err) {
    // The provider's reason goes to the log, not to the response, same as
    // me.service.js's sendPasswordChangeOtp — it can name the destination
    // number and the template, and the caller can do nothing with it either
    // way. The stored code is left behind for the next sweep.
    logger.error({ err, userId: user.id }, 'WhatsApp forgot-password OTP send failed');
    throw new ApiError('Could not send the code right now. Please try again in a moment.', 502);
  }

  return { phone: whatsapp.maskPhone(phone), expiresAt };
}

// Step 2: spend the code and write the new password. A wrong or missing code
// counts against the identifier's lockout budget exactly like a wrong
// password would, since it is the thing standing in for one here.
async function resetPasswordByIdentifierFor(identifier, otp, newPassword, isAllowedRole, door) {
  await loginLockout.assertNotLockedOut(identifier, door);

  const user = await findUserByIdentifier(identifier);
  if (!user || !user.is_active || !isAllowedRole(user.role)) {
    await loginLockout.recordFailure(identifier, door);
    throw new ApiError('No account found for that phone or email.', 404);
  }

  const { valid, reason } = await verifyAndConsumeOtp({ userId: user.id, otp, purpose: FORGOT_PASSWORD });
  if (!valid) {
    await loginLockout.recordFailure(identifier, door);
    throw new ApiError(reason, 400);
  }

  const pool = await getPool();
  const passwordHash = await bcrypt.hash(newPassword, 10);
  await pool
    .request()
    .input('userId', sql.BigInt, user.id)
    .input('passwordHash', sql.NVarChar, passwordHash)
    .query('UPDATE dbo.users SET password_hash = @passwordHash WHERE id = @userId; DELETE FROM dbo.refresh_tokens WHERE user_id = @userId');

  await loginLockout.clearFailures(identifier, door);
}

// Lodge staff only — reached from the public /login page.
function sendForgotPasswordOtp(identifier) {
  return sendForgotPasswordOtpFor(identifier, isLodgeRole, 'FORGOT');
}

function resetPasswordByIdentifier(identifier, otp, newPassword) {
  return resetPasswordByIdentifierFor(identifier, otp, newPassword, isLodgeRole, 'FORGOT');
}

// SUPERADMIN only — reached from the hidden /vt-internal login. Its own door
// name keeps its lockout budget separate from the lodge-staff one above, the
// same way adminLogin's 'ADMIN' door is separate from login's 'STAFF'.
function sendAdminForgotPasswordOtp(identifier) {
  return sendForgotPasswordOtpFor(identifier, (role) => role === 'SUPERADMIN', 'ADMIN_FORGOT');
}

function resetAdminPasswordByIdentifier(identifier, otp, newPassword) {
  return resetPasswordByIdentifierFor(identifier, otp, newPassword, (role) => role === 'SUPERADMIN', 'ADMIN_FORGOT');
}

// Vengurla Tech only — the hidden /vtadmin page. Counted separately from the
// staff door: the two have different budgets, and this one opens every property
// rather than one.
function adminLogin(credentials) {
  return loginWithRoles(credentials, (role) => role === 'SUPERADMIN', 'ADMIN');
}

// Silently renews a still-valid token before it expires, so an open shift
// isn't logged out mid-use — called by /auth/refresh, which sits behind
// `authenticate` and so only ever runs with a token that hasn't expired yet.
// Re-reads the account rather than trusting the JWT's claims: a user
// deactivated mid-shift must not get another 8 hours out of a token issued
// before that happened.
async function refresh(userClaims) {
  const user = await findUserById(userClaims.sub);
  if (!user || !user.is_active) {
    throw new ApiError('Session expired. Sign in again.', 401);
  }
  await touchLastSeen(user.id);
  return issueToken(user);
}

module.exports = {
  login,
  adminLogin,
  sendForgotPasswordOtp,
  resetPasswordByIdentifier,
  sendAdminForgotPasswordOtp,
  resetAdminPasswordByIdentifier,
  refresh,
  refreshWithToken,
  logout,
  touchLastSeen,
};
