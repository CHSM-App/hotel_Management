const { Router } = require('express');
const { z } = require('zod');
const { authenticate, requirePermission } = require('../../middleware/authenticate');
const { ApiError } = require('../../middleware/errorHandler');
const service = require('./formc.service');

// A blank string means "not given", same as the other optional text fields in the app.
const text = (max) =>
  z.preprocess(
    (v) => (typeof v === 'string' && v.trim() === '' ? undefined : v),
    z.string().trim().max(max, 'That looks too long — check it.').optional()
  );
const date = () =>
  z.preprocess(
    (v) => (typeof v === 'string' && v.trim() === '' ? undefined : v),
    z.string().regex(/^\d{4}-\d{2}-\d{2}$/, 'Use a valid date.').optional()
  );

const entrySchema = z.object({
  bookingGuestId: z.coerce.number().int().positive().nullable().optional(),
  nationality: z.string().trim().min(1, 'Enter the guest’s nationality.').max(80),
  dateOfBirth: date(),
  gender: text(10),
  homeAddress: text(400),
  passportNo: z.string().trim().min(1, 'Enter the passport number.').max(30),
  passportIssuePlace: text(80),
  passportIssueDate: date(),
  passportExpiry: date(),
  visaNo: text(30),
  visaType: text(40),
  visaIssuePlace: text(80),
  visaIssueDate: date(),
  visaExpiry: date(),
  arrivedFrom: text(120),
  arrivalDateIndia: date(),
  arrivalPort: text(80),
  nextDestination: text(120),
  purposeOfVisit: text(120),
});
const bodySchema = z.object({ guests: z.array(entrySchema).max(50) });

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const staff = requirePermission('bookings.manage');
const canSee = requirePermission('bookings.manage', 'guests.view');
const router = Router();

router.get('/bookings/:id', authenticate, canSee, async (req, res, next) => {
  try {
    res.json({ guests: await service.listForBooking(req.user.lodgeId, Number(req.params.id)) });
  } catch (err) {
    next(err);
  }
});

router.put('/bookings/:id', authenticate, staff, async (req, res, next) => {
  try {
    const parsed = bodySchema.safeParse(req.body);
    if (!parsed.success) throw new ApiError(parsed.error.issues[0].message, 400);
    res.json({ guests: await service.replaceForBooking(req.user.lodgeId, Number(req.params.id), parsed.data.guests) });
  } catch (err) {
    next(err);
  }
});

router.get('/report', authenticate, canSee, async (req, res, next) => {
  try {
    const { fromDate = '', toDate = '' } = req.query;
    if (!DATE_RE.test(fromDate) || !DATE_RE.test(toDate) || toDate < fromDate) {
      throw new ApiError('Choose a valid date range.', 400);
    }
    res.json(await service.getFormCReport(req.user.lodgeId, fromDate, toDate));
  } catch (err) {
    next(err);
  }
});

module.exports = router;
