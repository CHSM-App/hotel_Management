const meService = require('./me.service');
const push = require('../notifications/push');
const { changePasswordSchema, sendPasswordOtpSchema, updateMyLodgeSchema, settingsSchema } = require('./me.schema');
const { ApiError } = require('../../middleware/errorHandler');

async function getMeHandler(req, res, next) {
  try {
    const me = await meService.getMe(req.user.sub);
    res.json(me);
  } catch (err) {
    next(err);
  }
}

async function registerDeviceTokenHandler(req, res, next) {
  try {
    const { token, platform } = req.body ?? {};
    if (typeof token !== 'string' || !token || token.length > 512) throw new ApiError('A device token is required.', 400);
    await push.registerToken(req.user.lodgeId, req.user.sub, token, platform === 'ios' ? 'ios' : 'android');
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}

async function removeDeviceTokenHandler(req, res, next) {
  try {
    const { token } = req.body ?? {};
    if (typeof token === 'string' && token) await push.removeToken(req.user.sub, token);
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}

async function updateMyLodgeHandler(req, res, next) {
  try {
    const parsed = updateMyLodgeSchema.safeParse(req.body ?? {});
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    await meService.updateMyLodge(req.user.lodgeId, parsed.data);
    const me = await meService.getMe(req.user.sub);
    res.json(me);
  } catch (err) {
    next(err);
  }
}

async function updateMyLodgeLogoHandler(req, res, next) {
  try {
    await meService.updateMyLodgeLogo(req.user.lodgeId, req.file.filename);
    const me = await meService.getMe(req.user.sub);
    res.json(me);
  } catch (err) {
    next(err);
  }
}

async function removeMyLodgeLogoHandler(req, res, next) {
  try {
    await meService.removeMyLodgeLogo(req.user.lodgeId);
    const me = await meService.getMe(req.user.sub);
    res.json(me);
  } catch (err) {
    next(err);
  }
}

async function updateMyLodgeHeroImageHandler(req, res, next) {
  try {
    await meService.updateMyLodgeHeroImage(req.user.lodgeId, req.file.filename);
    const me = await meService.getMe(req.user.sub);
    res.json(me);
  } catch (err) {
    next(err);
  }
}

async function removeMyLodgeHeroImageHandler(req, res, next) {
  try {
    await meService.removeMyLodgeHeroImage(req.user.lodgeId);
    const me = await meService.getMe(req.user.sub);
    res.json(me);
  } catch (err) {
    next(err);
  }
}

async function sendPasswordOtpHandler(req, res, next) {
  try {
    const parsed = sendPasswordOtpSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const { phone, expiresAt } = await meService.sendPasswordChangeOtp(
      req.user.sub,
      parsed.data.currentPassword
    );
    res.json({ phone, expiresAt });
  } catch (err) {
    next(err);
  }
}

async function changePasswordHandler(req, res, next) {
  try {
    const parsed = changePasswordSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    await meService.changePassword(
      req.user.sub,
      parsed.data.currentPassword,
      parsed.data.newPassword,
      parsed.data.otp
    );
    res.status(204).end();
  } catch (err) {
    next(err);
  }
}

async function getMySettingsHandler(req, res, next) {
  try {
    res.json(await meService.getMySettings(req.user.lodgeId));
  } catch (err) {
    next(err);
  }
}

async function updateMySettingsHandler(req, res, next) {
  try {
    const parsed = settingsSchema.safeParse(req.body ?? {});
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    res.json(await meService.updateMySettings(req.user.lodgeId, parsed.data));
  } catch (err) {
    next(err);
  }
}

module.exports = {
  getMySettingsHandler,
  updateMySettingsHandler,
  getMeHandler,
  registerDeviceTokenHandler,
  removeDeviceTokenHandler,
  sendPasswordOtpHandler,
  changePasswordHandler,
  updateMyLodgeHandler,
  updateMyLodgeLogoHandler,
  removeMyLodgeLogoHandler,
  updateMyLodgeHeroImageHandler,
  removeMyLodgeHeroImageHandler,
};
