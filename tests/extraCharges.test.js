const test = require('node:test');
const assert = require('node:assert');
const { priceStayBill } = require('../src/modules/billing/billing.service');

// A free-text extra ("Extra 1 hour") is more of the room supply: it lands in the
// room subtotal, is taxed at the final night's slab, and totals into the bill.
test('extra charges add to the room subtotal and are taxed like the room', () => {
  const booking = { nightly_breakdown: JSON.stringify([{ total: 1000 }]), late_checkout_charge: 0, is_gst_registered: true };
  const slabs = [{ maxAmount: null, ratePercent: 12 }];
  const run = (extraCharges) =>
    priceStayBill(booking, [], { includeLateCheckout: false, discountAmount: 0, slabs, foodRate: null, extraCharges });

  const base = run([]);
  const withExtra = run([{ label: 'Extra 1 hour', amount: 500 }, { label: 'Extra bed', amount: 300 }]);

  assert.strictEqual(base.gst.totalAmount, 1000);
  assert.strictEqual(withExtra.gst.subtotal, 1800);
  assert.strictEqual(withExtra.gst.totalAmount, 1800);
  assert.strictEqual(withExtra.gst.cgstAmount + withExtra.gst.sgstAmount, 192.86); // 12% inside 1800
  assert.strictEqual(withExtra.nonGst.totalAmount, 1800);
  assert.strictEqual(withExtra.grossExtra, 800);
});
