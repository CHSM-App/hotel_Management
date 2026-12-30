const { loginSchema, sendForgotPasswordOtpSchema, forgotPasswordSchema } = require('./auth.schema');
const authService = require('./auth.service');
const { ApiError } = require('../../middleware/errorHandler');

function parseCredentials(body) {
  const parsed = loginSchema.safeParse(body);
  if (!parsed.success) {
    throw new ApiError(parsed.error.issues[0].message, 400);
  }
  return parsed.data;
}

async function loginHandler(req, res, next) {
  try {
    // Only the app asks to stay signed in; the web keeps its 8-hour session.
    const staySignedIn = req.get('x-client') === 'app';
    const session = await authService.login(parseCredentials(req.body), { staySignedIn });
    res.json(session);
  } catch (err) {
    next(err);
  }
}

async function adminLoginHandler(req, res, next) {
  try {
    const session = await authService.adminLogin(parseCredentials(req.body));
    res.json(session);
  } catch (err) {
    next(err);
  }
}

// The app's renewal, by refresh token. Without one, falls through to the older
// still-valid-access-token renewal that installed app versions use.
async function refreshTokenHandler(req, res, next) {
  const refreshToken = req.body?.refreshToken;
  if (typeof refreshToken !== 'string' || !refreshToken) return next();
  try {
    res.json(await authService.refreshWithToken(refreshToken));
  } catch (err) {
    next(err);
  }
}

async function logoutHandler(req, res, next) {
  try {
    const refreshToken = req.body?.refreshToken;
    if (typeof refreshToken === 'string' && refreshToken) await authService.logout(refreshToken);
    res.status(204).end();
  } catch (err) {
    next(err);
  }
}

async function refreshHandler(req, res, next) {
  try {
    const session = await authService.refresh(req.user);
    res.json(session);
  } catch (err) {
    next(err);
  }
}

async function sendForgotPasswordOtpHandler(req, res, next) {
  try {
    const parsed = sendForgotPasswordOtpSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const result = await authService.sendForgotPasswordOtp(parsed.data.identifier.trim());
    res.json(result);
  } catch (err) {
    next(err);
  }
}

async function forgotPasswordHandler(req, res, next) {
  try {
    const parsed = forgotPasswordSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    await authService.resetPasswordByIdentifier(
      parsed.data.identifier.trim(),
      parsed.data.otp,
      parsed.data.newPassword
    );
    res.status(204).end();
  } catch (err) {
    next(err);
  }
}

async function sendAdminForgotPasswordOtpHandler(req, res, next) {
  try {
    const parsed = sendForgotPasswordOtpSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const result = await authService.sendAdminForgotPasswordOtp(parsed.data.identifier.trim());
    res.json(result);
  } catch (err) {
    next(err);
  }
}

async function adminForgotPasswordHandler(req, res, next) {
  try {
    const parsed = forgotPasswordSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    await authService.resetAdminPasswordByIdentifier(
      parsed.data.identifier.trim(),
      parsed.data.otp,
      parsed.data.newPassword
    );
    res.status(204).end();
  } catch (err) {
    next(err);
  }
}

module.exports = {
  loginHandler,
  adminLoginHandler,
  refreshHandler,
  refreshTokenHandler,
  logoutHandler,
  sendForgotPasswordOtpHandler,
  forgotPasswordHandler,
  sendAdminForgotPasswordOtpHandler,
  adminForgotPasswordHandler,
};
