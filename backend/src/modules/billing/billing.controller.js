const {
  issueInvoiceSchema,
  voidInvoiceSchema,
  advanceReceiptSchema,
  voidAdvanceReceiptSchema,
} = require('./billing.schema');
const billingService = require('./billing.service');
const advanceReceiptsService = require('./advanceReceipts.service');
const eventBillingService = require('./eventBilling.service');
const seriesService = require('./series.service');
const billShareService = require('./billShare.service');
const receiptShareService = require('./receiptShare.service');
const { ApiError } = require('../../middleware/errorHandler');
const { parseClientTime } = require('../bookings/clientTime');

async function listBillableBookingsHandler(req, res, next) {
  try {
    const bookings = await billingService.listBillableBookings(req.user.lodgeId);
    res.json({ bookings });
  } catch (err) {
    next(err);
  }
}

// Functions waiting for their bill: confirmed, not yet settled, and over — by
// the desk marking them completed or by their booked end passing. One booked
// for next month is not "ready to bill" the day it is taken. Served from
// billing rather than from /events so the billing desk needs billing.manage
// and nothing else — the events list itself is behind events.manage.
async function listBillableEventsHandler(req, res, next) {
  try {
    // Required here, not at the top: events.service reaches back into billing.
    const eventsService = require('../events/events.service');
    const confirmed = await eventsService.listEventBookings(req.user.lodgeId, { status: 'CONFIRMED' });
    const now = Date.now();
    const events = confirmed.filter((e) => e.completedAt || new Date(e.endAt).getTime() <= now);
    res.json({ events });
  } catch (err) {
    next(err);
  }
}

// A preview is re-fetched on every keystroke in the discount box, so a
// half-typed or nonsense figure prices the bill at full price rather than
// erroring under the cursor. The service caps it at what is on the bill.
function parseDiscount(raw) {
  const value = Number(raw);
  return Number.isFinite(value) && value > 0 ? value : 0;
}

// ?extraCharges=[{label,amount}] as JSON; junk reads as none, the service cleans the rest.
function parseExtraCharges(raw) {
  try {
    const v = JSON.parse(String(raw ?? '[]'));
    return Array.isArray(v) ? v : [];
  } catch {
    return [];
  }
}

async function previewBillHandler(req, res, next) {
  try {
    const preview = await billingService.previewBill(req.user.lodgeId, Number(req.params.bookingId), {
      // The billing desk re-previews with this off to see the bill without the
      // overstay charge before committing to it. Absent means "as agreed at
      // checkout", so only the explicit string turns it off.
      includeLateCheckout: req.query.includeLateCheckout !== 'false',
      discountAmount: parseDiscount(req.query.discountAmount),
      extraCharges: parseExtraCharges(req.query.extraCharges),
      discountReason: typeof req.query.discountReason === 'string' ? req.query.discountReason.slice(0, 100) : null,
      // What the desk wants the guest to hand over. When set it wins: the
      // service solves for the discount that lands there and ignores any
      // discount sent alongside it.
      targetTotal: parseDiscount(req.query.targetTotal),
      // Present while the guest is still checked in and the bill is being
      // prepared as their checkout: priced as if they left now.
      settle: settleScope(req),
    });
    res.json(preview);
  } catch (err) {
    next(err);
  }
}

// `?settle=1&roomId=..` — see billing.service scopeBooking. A late-checkout
// fee is no longer taken at checkout; an old client's `lateCharge` is ignored.
function settleScope(req) {
  if (req.query.settle !== '1') return null;
  return {
    settle: true,
    lateCharge: 0,
    roomId: req.query.roomId ? Number(req.query.roomId) : null,
  };
}

// Bill and check out in one step: the booking leaves CHECKED_IN only if this
// whole request succeeds. With a roomId and other rooms staying, only that room
// pays and leaves (no invoice yet); otherwise the final invoice is written.
// What happened, for the booking's history (middleware/bookingEditLog.js).
const logChanges = (res, changes) => {
  res.locals.editLog = { changes: changes.map(([field, to]) => ({ field, from: null, to })) };
};
const billText = (invoice) => `${invoice.invoiceNumber} · ₹${invoice.totalAmount}`;

async function settleCheckoutHandler(req, res, next) {
  try {
    const parsed = issueInvoiceSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const bookingId = Number(req.params.bookingId);
    const roomId = req.params.roomId ? Number(req.params.roomId) : null;

    // When the guest really left and the bill was really written, if the desk
    // did it offline: recorded as they happened, not as they reached us. The
    // bill is never dated before the departure it bills.
    const checkedOutAt = parseClientTime(parsed.data.checkedOutAt, 'The check-out time');
    let invoiceAt = parseClientTime(parsed.data.invoiceAt, 'The bill time') ?? checkedOutAt;
    if (checkedOutAt && invoiceAt && invoiceAt < checkedOutAt) invoiceAt = checkedOutAt;
    const roomTimes = parsed.data.roomCheckOutTimes;
    const departures = roomTimes
      ? Object.fromEntries(
          Object.entries(roomTimes).map(([id, at]) => [id, parseClientTime(at, 'The check-out time')])
        )
      : checkedOutAt;
    const warnings = [];
    const data = {
      ...parsed.data,
      checkedOutAt: departures,
      invoiceAt,
      offlineReplay: req.get('X-Offline-Replay') === '1',
      warnings,
    };

    const result =
      roomId != null
        ? await billingService.settleRoomCheckout(req.user.lodgeId, req.user.sub, bookingId, roomId, data)
        : {
            mode: 'FINAL',
            invoice: await billingService.issueInvoice(req.user.lodgeId, req.user.sub, bookingId, data, {
              settle: { lateCharge: 0, checkedOutAt: departures, invoiceAt },
            }),
          };
    logChanges(
      res,
      result.mode === 'ROOM'
        ? [
            ['Checked out', `Room ${result.settlement.roomNumber}`],
            ['Collected', `₹${result.settlement.collected}`],
          ]
        : [
            ['Checked out', 'Stay billed'],
            ['Bill', billText(result.invoice)],
          ]
    );
    res.status(201).json(warnings.length ? { ...result, warnings } : result);
  } catch (err) {
    next(err);
  }
}

async function issueInvoiceHandler(req, res, next) {
  try {
    const parsed = issueInvoiceSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const invoice = await billingService.issueInvoice(
      req.user.lodgeId,
      req.user.sub,
      Number(req.params.bookingId),
      parsed.data
    );
    logChanges(res, [['Bill issued', billText(invoice)]]);
    res.status(201).json({ invoice });
  } catch (err) {
    next(err);
  }
}

// ---------------------------------------------------------------------------
// Functions — the bill and the advance receipts against an event booking
// ---------------------------------------------------------------------------

async function previewEventBillHandler(req, res, next) {
  try {
    const preview = await eventBillingService.previewEventBill(req.user.lodgeId, Number(req.params.eventId), {
      discountAmount: parseDiscount(req.query.discountAmount),
      discountReason: typeof req.query.discountReason === 'string' ? req.query.discountReason.slice(0, 100) : null,
      targetTotal: parseDiscount(req.query.targetTotal),
      extraCharges: parseExtraCharges(req.query.extraCharges),
    });
    res.json(preview);
  } catch (err) {
    next(err);
  }
}

async function issueEventInvoiceHandler(req, res, next) {
  try {
    const parsed = issueInvoiceSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const invoice = await eventBillingService.issueEventInvoice(
      req.user.lodgeId,
      req.user.sub,
      Number(req.params.eventId),
      parsed.data
    );
    res.status(201).json({ invoice });
  } catch (err) {
    next(err);
  }
}

async function previewEventAdvanceReceiptHandler(req, res, next) {
  try {
    const parsed = advanceReceiptSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const receipt = await advanceReceiptsService.previewEventAdvanceReceipt(
      req.user.lodgeId,
      Number(req.params.eventId),
      parsed.data
    );
    res.json({ receipt });
  } catch (err) {
    next(err);
  }
}

async function issueEventAdvanceReceiptHandler(req, res, next) {
  try {
    const parsed = advanceReceiptSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const receipt = await advanceReceiptsService.issueEventAdvanceReceipt(
      req.user.lodgeId,
      req.user.sub,
      Number(req.params.eventId),
      parsed.data
    );
    res.status(201).json({ receipt });
  } catch (err) {
    next(err);
  }
}

async function listEventAdvanceReceiptsHandler(req, res, next) {
  try {
    const receipts = await advanceReceiptsService.listAdvanceReceiptsForEvent(
      req.user.lodgeId,
      Number(req.params.eventId)
    );
    res.json({ receipts });
  } catch (err) {
    next(err);
  }
}

// The restaurant side of the queue: tables holding delivered food that nobody
// has paid for yet.
async function listOpenFoodTabsHandler(req, res, next) {
  try {
    const tabs = await billingService.listOpenFoodTabs(req.user.lodgeId);
    res.json({ tabs });
  } catch (err) {
    next(err);
  }
}

async function extraChargeSuggestionsHandler(req, res, next) {
  try {
    res.json({ suggestions: await billingService.listExtraChargeSuggestions(req.user.lodgeId) });
  } catch (err) {
    next(err);
  }
}

async function listInHouseGuestsHandler(req, res, next) {
  try {
    res.json({ guests: await billingService.listInHouseGuests(req.user.lodgeId) });
  } catch (err) {
    next(err);
  }
}

async function addTabToRoomBillHandler(req, res, next) {
  try {
    const bookingId = Number(req.body?.bookingId);
    if (!Number.isSafeInteger(bookingId) || bookingId <= 0) {
      throw new ApiError('Pick the guest to charge.', 400);
    }
    res.json(await billingService.addTabToRoomBill(req.user.lodgeId, req.params.tab, bookingId, parseDiscount(req.body?.discountAmount)));
  } catch (err) {
    next(err);
  }
}

// The tab segment is "counter", "table-<id>" or "room-<id>" — one payer's
// running total, whichever of the three it is. Passed through as written and
// validated in the service, which is the thing that turns it into SQL: parsing
// it to a number here is what let a malformed segment reach the driver as NaN
// and come back a 500 instead of a 400.
async function previewFoodBillHandler(req, res, next) {
  try {
    const preview = await billingService.previewFoodBill(req.user.lodgeId, req.params.tab, {
      discountAmount: parseDiscount(req.query.discountAmount),
      extraCharges: parseExtraCharges(req.query.extraCharges),
      targetTotal: parseDiscount(req.query.targetTotal),
    });
    res.json(preview);
  } catch (err) {
    next(err);
  }
}

async function issueFoodInvoiceHandler(req, res, next) {
  try {
    const parsed = issueInvoiceSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const invoice = await billingService.issueFoodInvoice(
      req.user.lodgeId,
      req.user.sub,
      req.params.tab,
      parsed.data
    );
    res.status(201).json({ invoice });
  } catch (err) {
    next(err);
  }
}

// Service bills: the chosen uses travel as ?ids=1,2 on the preview and as
// usageIds in the issue/add-to-room body.
function parseIds(raw) {
  const list = Array.isArray(raw) ? raw : String(raw ?? '').split(',');
  const ids = [...new Set(list.map(Number))];
  if (ids.length === 0 || ids.length > 200 || !ids.every((n) => Number.isSafeInteger(n) && n > 0)) {
    throw new ApiError('Select at least one service.', 400);
  }
  return ids;
}

async function previewServiceBillHandler(req, res, next) {
  try {
    res.json(
      await billingService.previewServiceBill(req.user.lodgeId, parseIds(req.query.ids), {
        discountAmount: parseDiscount(req.query.discountAmount),
      })
    );
  } catch (err) {
    next(err);
  }
}

async function issueServiceInvoiceHandler(req, res, next) {
  try {
    const parsed = issueInvoiceSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const invoice = await billingService.issueServiceInvoice(
      req.user.lodgeId,
      req.user.sub,
      parseIds(req.body?.usageIds),
      parsed.data
    );
    res.status(201).json({ invoice });
  } catch (err) {
    next(err);
  }
}

async function addServicesToRoomBillHandler(req, res, next) {
  try {
    const bookingId = Number(req.body?.bookingId);
    if (!Number.isSafeInteger(bookingId) || bookingId <= 0) {
      throw new ApiError('Pick the guest to charge.', 400);
    }
    res.json(await billingService.addServicesToRoomBill(req.user.lodgeId, parseIds(req.body?.usageIds), bookingId));
  } catch (err) {
    next(err);
  }
}

async function listInvoicesHandler(req, res, next) {
  try {
    const day = (v) => (/^\d{4}-\d{2}-\d{2}$/.test(String(v || '')) ? String(v) : null);
    const invoices = await billingService.listInvoices(req.user.lodgeId, {
      stream: ['restaurant', 'services', 'laundry'].includes(req.query.stream) ? req.query.stream : null,
      from: day(req.query.from),
      to: day(req.query.to),
    });
    res.json({ invoices });
  } catch (err) {
    next(err);
  }
}

async function getInvoiceHandler(req, res, next) {
  try {
    const invoice = await billingService.getInvoice(req.user.lodgeId, Number(req.params.id));
    res.json({ invoice });
  } catch (err) {
    next(err);
  }
}

async function voidInvoiceHandler(req, res, next) {
  try {
    const parsed = voidInvoiceSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const invoice = await billingService.voidInvoice(req.user.lodgeId, Number(req.params.id), parsed.data.reason);
    // :id is the bill here, and a food or event bill has no booking.
    res.locals.bookingId = invoice.bookingId ?? null;
    logChanges(res, [['Bill voided', billText(invoice)], ['Reason', parsed.data.reason]]);
    res.json({ invoice });
  } catch (err) {
    next(err);
  }
}

// Advance receipts — the document handed to a guest who pays before the stay.

// The receipt as it will print, before the number is burned. A preview is the
// only way the desk can check the figures against what the guest is handing
// over without committing to a document.
async function previewAdvanceReceiptHandler(req, res, next) {
  try {
    const parsed = advanceReceiptSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const receipt = await advanceReceiptsService.previewAdvanceReceipt(
      req.user.lodgeId,
      Number(req.params.bookingId),
      parsed.data
    );
    res.json({ receipt });
  } catch (err) {
    next(err);
  }
}

async function issueAdvanceReceiptHandler(req, res, next) {
  try {
    const parsed = advanceReceiptSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const receipt = await advanceReceiptsService.issueAdvanceReceipt(
      req.user.lodgeId,
      req.user.sub,
      Number(req.params.bookingId),
      parsed.data
    );
    logChanges(res, [['Advance received', `${receipt.receiptNumber} · ₹${receipt.amountReceived}`]]);
    res.status(201).json({ receipt });
  } catch (err) {
    next(err);
  }
}

async function issueHeldAdvanceReceiptHandler(req, res, next) {
  try {
    const receipt = await advanceReceiptsService.issueReceiptForHeldAdvance(
      req.user.lodgeId,
      req.user.sub,
      Number(req.params.bookingId)
    );
    logChanges(res, [['Advance receipt', `${receipt.receiptNumber} · ₹${receipt.amountReceived}`]]);
    res.status(201).json({ receipt });
  } catch (err) {
    next(err);
  }
}

// Every receipt this property has written, for the bills list — which shows
// advance receipts and final bills together, because both are money taken.
async function listAllAdvanceReceiptsHandler(req, res, next) {
  try {
    const receipts = await advanceReceiptsService.listAdvanceReceipts(req.user.lodgeId);
    res.json({ receipts });
  } catch (err) {
    next(err);
  }
}

async function listAdvanceReceiptsHandler(req, res, next) {
  try {
    const receipts = await advanceReceiptsService.listAdvanceReceiptsForBooking(
      req.user.lodgeId,
      Number(req.params.bookingId)
    );
    res.json({ receipts });
  } catch (err) {
    next(err);
  }
}

async function getAdvanceReceiptHandler(req, res, next) {
  try {
    const receipt = await advanceReceiptsService.getAdvanceReceipt(req.user.lodgeId, Number(req.params.id));
    res.json({ receipt });
  } catch (err) {
    next(err);
  }
}

async function voidAdvanceReceiptHandler(req, res, next) {
  try {
    const parsed = voidAdvanceReceiptSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new ApiError(parsed.error.issues[0].message, 400);
    }
    const receipt = await advanceReceiptsService.voidAdvanceReceipt(
      req.user.lodgeId,
      Number(req.params.id),
      parsed.data.reason
    );
    res.json({ receipt });
  } catch (err) {
    next(err);
  }
}

// ---------------------------------------------------------------------------
// Document serials
// ---------------------------------------------------------------------------

async function getSeriesHandler(req, res, next) {
  try {
    res.json(await seriesService.listSeries(req.user.lodgeId));
  } catch (err) {
    next(err);
  }
}

async function updateSeriesHandler(req, res, next) {
  try {
    const series = String(req.params.series || '').toUpperCase();
    // Number(), not parseInt(): "12abc" should be rejected outright rather than
    // silently becoming 12 on a field that decides what a tax document is
    // numbered. The service enforces the integer and range rules.
    const nextNumber = Number(req.body?.nextNumber);
    const updated = await seriesService.updateSeries(req.user.lodgeId, series, nextNumber);
    res.json(updated);
  } catch (err) {
    next(err);
  }
}

// Sends the bill the browser just built to the guest's WhatsApp. The PDF
// arrives as multipart (billShareUpload has already written it to disk and put
// it on req.file); the number, when the desk typed one, rides alongside it in
// the same form body.
async function shareInvoiceWhatsAppHandler(req, res, next) {
  try {
    const result = await billShareService.shareInvoiceOnWhatsApp(
      req.user.lodgeId,
      req.user.sub,
      Number(req.params.id),
      { file: req.file, phone: req.body?.phone }
    );
    res.json(result);
  } catch (err) {
    next(err);
  }
}

async function listInvoiceSharesHandler(req, res, next) {
  try {
    const shares = await billShareService.listShares(req.user.lodgeId, Number(req.params.id));
    res.json({ shares, whatsAppAvailable: billShareService.whatsAppAvailable() });
  } catch (err) {
    next(err);
  }
}

// Same shape as shareInvoiceWhatsAppHandler, against an advance receipt.
async function shareReceiptWhatsAppHandler(req, res, next) {
  try {
    const result = await receiptShareService.shareReceiptOnWhatsApp(
      req.user.lodgeId,
      req.user.sub,
      Number(req.params.id),
      { file: req.file, phone: req.body?.phone }
    );
    res.json(result);
  } catch (err) {
    next(err);
  }
}

async function listReceiptSharesHandler(req, res, next) {
  try {
    const shares = await receiptShareService.listShares(req.user.lodgeId, Number(req.params.id));
    res.json({ shares, whatsAppAvailable: receiptShareService.whatsAppAvailable() });
  } catch (err) {
    next(err);
  }
}

module.exports = {
  settleCheckoutHandler,
  shareInvoiceWhatsAppHandler,
  listInvoiceSharesHandler,
  shareReceiptWhatsAppHandler,
  listReceiptSharesHandler,
  listBillableBookingsHandler,
  listBillableEventsHandler,
  previewEventBillHandler,
  issueEventInvoiceHandler,
  previewEventAdvanceReceiptHandler,
  issueEventAdvanceReceiptHandler,
  listEventAdvanceReceiptsHandler,
  listOpenFoodTabsHandler,
  listInHouseGuestsHandler,
  extraChargeSuggestionsHandler,
  addTabToRoomBillHandler,
  previewFoodBillHandler,
  issueFoodInvoiceHandler,
  previewServiceBillHandler,
  issueServiceInvoiceHandler,
  addServicesToRoomBillHandler,
  previewBillHandler,
  issueInvoiceHandler,
  listInvoicesHandler,
  getInvoiceHandler,
  voidInvoiceHandler,
  previewAdvanceReceiptHandler,
  issueAdvanceReceiptHandler,
  issueHeldAdvanceReceiptHandler,
  listAllAdvanceReceiptsHandler,
  listAdvanceReceiptsHandler,
  getAdvanceReceiptHandler,
  voidAdvanceReceiptHandler,
  getSeriesHandler,
  updateSeriesHandler,
};
