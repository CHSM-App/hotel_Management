const fs = require('fs');
const { logger } = require('./logger');

// firebase-admin, started once and only if configured. Without
// FIREBASE_SERVICE_ACCOUNT (a path to the service-account JSON, or the JSON
// itself) push is simply off: the app runs exactly as before.
let messaging;

function getMessaging() {
  if (messaging !== undefined) return messaging;
  messaging = null;
  const raw = process.env.FIREBASE_SERVICE_ACCOUNT?.trim();
  if (!raw) return messaging;
  try {
    const admin = require('firebase-admin');
    const json = raw.startsWith('{') ? raw : fs.readFileSync(raw, 'utf8');
    admin.initializeApp({ credential: admin.credential.cert(JSON.parse(json)) });
    messaging = admin.messaging();
  } catch (err) {
    logger.error({ err }, 'firebase init failed — push notifications disabled');
  }
  return messaging;
}

module.exports = { getMessaging };
