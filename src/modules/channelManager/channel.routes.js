const { Router } = require('express');
const { ApiError } = require('../../middleware/errorHandler');
const { credentialsMatch } = require('./channel.mapper');
const service = require('./channel.service');
const { aiosellAuthLimiter } = require('../../middleware/rateLimit');

// Aiosell's reservation webhook. Not on the site JWT: Aiosell signs in with the
// Basic credentials we gave it at onboarding, which live in their own env vars,
// so rotating them touches nothing else (same idea as /internal/billing).
const router = Router();

function requireAiosellAuth(req, res, next) {
  const user = process.env.AIOSELL_WEBHOOK_USER;
  const pass = process.env.AIOSELL_WEBHOOK_PASS;
  if (!user || !pass) {
    // Misconfiguration, not a client error: the feature was never switched on.
    return res.status(503).json({ success: false, message: 'Aiosell integration is not configured on this server.' });
  }
  if (!credentialsMatch(req.headers.authorization, user, pass)) {
    return next(new ApiError('Not authorized.', 401));
  }
  next();
}

// GET /integrations/aiosell/health: open it in a browser to see the route is
// loaded and whether the login pair is set. No login, and it reveals no values.
router.get('/health', (req, res) =>
  res.json({
    ok: true,
    webhookCredentialsSet: Boolean(process.env.AIOSELL_WEBHOOK_USER && process.env.AIOSELL_WEBHOOK_PASS),
    outboundConfigured: require('./aiosell.client').configured(),
  })
);

// POST /integrations/aiosell/reservation  (book | modify | cancel, by `action`)
router.post('/reservation', aiosellAuthLimiter, requireAiosellAuth, async (req, res, next) => {
  try {
    // Only reached when the booking really was created, changed or cancelled;
    // anything else is thrown as an error carrying the reason. `message` stays the
    // wording Aiosell documents, `detail` says what happened here.
    const { message, detail } = await service.handleReservation(req.body);
    res.json({ success: true, message, detail });
  } catch (err) {
    next(err);
  }
});

module.exports = router;
