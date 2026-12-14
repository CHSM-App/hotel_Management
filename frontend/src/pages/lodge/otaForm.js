// What the booking form does with a platform booking's details (OtaBooking.jsx
// draws them). Kept in the shape the server and the app's drafts take.
export const emptyOta = () => ({ channel: '', externalBookingId: '', amount: '', commission: '', pah: false });

// The first thing still missing, as [field id, message], or null.
export function otaProblem(ota) {
  if (!ota.channel.trim()) return ota.other ? ['otaOther', 'Enter the platform name.'] : ['otaPlatform', 'Choose the platform.'];
  if (!String(ota.externalBookingId).trim()) return ['otaBookingId', 'Enter the platform booking ID.'];
  if (!(Number(ota.amount) > 0)) return ['otaAmount', 'Enter the amount the platform sold the stay for.'];
  if (Number(ota.commission || 0) < 0) return ['otaCommission', 'A commission can’t be negative.'];
  return null;
}

export const otaPayload = (ota) => ({
  channel: ota.channel.trim().toLowerCase(),
  externalBookingId: String(ota.externalBookingId).trim(),
  amount: Number(ota.amount),
  pah: ota.pah,
  ...(String(ota.commission ?? '') !== '' ? { commission: Number(ota.commission) } : {}),
  ...(ota.mealPlan ? { mealPlan: ota.mealPlan } : {}),
});

export const otaFromBooking = (b) => ({
  channel: b.channel ?? '',
  externalBookingId: b.externalBookingId ?? '',
  amount: String(b.otaPrepaidAmount ?? b.totalPrice ?? ''),
  commission: b.otaCommission ? String(b.otaCommission) : '',
  pah: Boolean(b.payAtHotel),
  ...(b.mealPlan ? { mealPlan: b.mealPlan } : {}),
});
