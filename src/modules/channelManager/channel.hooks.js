// Wraps a service function whose first argument is the lodge id so that, once
// it has succeeded, the channel manager is told stock or prices may have
// changed. The push is queued (best effort, never throws), so editing a price
// or a room is never held up by, or failed by, the channel manager.
//
// sync is required inside the wrapper, not at the top: this file is required
// by the very services sync ends up reading from.
const pushAfter = (fn) =>
  async function wrapped(lodgeId, ...args) {
    const result = await fn(lodgeId, ...args);
    try {
      const sync = require('./channel.sync');
      void sync.queueFullRange(lodgeId);
    } catch {
      // Best effort.
    }
    return result;
  };

module.exports = { pushAfter };
