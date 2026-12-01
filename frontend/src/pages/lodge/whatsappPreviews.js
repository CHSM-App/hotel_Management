// What each guest WhatsApp message looks like, filled with demo details so an
// owner can see it without sending anything. Wording mirrors the approved Meta
// templates (hotel_booking_confirm_message, hotel_walkin_booking_confirmation,
// hotel_cancel_booking, hotel_bill, hotel_adv_receipt); {{n}} are this file's
// own slots. If a template is re-approved with new wording, update it here too.
const TEMPLATES = {
  waAutoBooking: {
    label: 'Booking confirmation',
    body:
      'Hotel Booking Confirmation\n\n' +
      'Dear Customer {{1}},\n\nThank you for choosing {{2}}! Your booking is confirmed.\n\n' +
      'Room No: {{3}}\nCheck-in: {{4}}\nCheck-out: {{5}}\n\n' +
      'Advance Paid: ₹{{6}}\nBalance Due: ₹{{7}}\n\nAdditional Information: {{8}}\n\n' +
      'Directions: {{9}}\nContact: {{10}}\n\nWe look forward to welcoming you!',
  },
  waAutoWalkin: {
    label: 'Walk-in welcome',
    body:
      'Walk-in Booking Confirmation\n\nDear {{1}}, welcome to {{2}}!  🎉\n\n' +
      'Your check-in has been completed successfully, and your room is ready.\n\n' +
      'Booking ID: {{3}}\nRoom Number: {{4}}\nCheck-in Date: {{5}}\nCheck-out Date: {{6}}\n' +
      'Advance Paid: ₹{{7}}\nBalance Due: ₹{{8}}\n\n{{9}}\n\n' +
      "Need anything during your stay? Please contact us at {{10}}. We're happy to help.\n\n" +
      'Wishing you a warm and restful stay!',
  },
  waAutoCancel: {
    label: 'Booking cancelled',
    body:
      'Hotel Booking Cancellation\n\nDear Customer {{1}},\n\n{{2}}\n\n' +
      'Your booking has been cancelled as per your request.\n\n' +
      'Booking Details:\nBooking ID: {{3}}\nRoom No: {{4}}\nCheck-in: {{5}}\nCheck-out: {{6}}\n\n' +
      'Cancellation Reason: {{7}}\n\nRefund Details: {{8}}\n\n' +
      'Your refund will be processed within a few business days.\n\n' +
      'If you did not request this cancellation, please contact us at {{9}}.\n\n' +
      'We hope to welcome you another time.',
  },
  waAutoBill: {
    label: 'Bill link',
    body:
      'Hotel Bill – {{1}}\n\nDear Guest {{2}},\n\n' +
      'Thank you for staying with us! Your bill for Booking No. {{3}} is ready.\n\n' +
      'Total Amount: ₹{{4}}\nStay Duration: {{5}} to {{6}}\n\n' +
      'View / Download Your Bill:\n{{7}}\n\n' +
      'For any queries, please feel free to contact us.\n\nThank you for choosing us!',
  },
  waAutoReceipt: {
    label: 'Advance receipt',
    body:
      'Hotel Advance Payment Receipt\n\nHello {{1}},\n\nThank you for your payment to {{2}}.\n\n' +
      'Your advance payment has been received successfully.\n\n' +
      'Receipt No.: {{3}}\nAmount Paid: ₹{{4}}\nPayment Method: {{5}}\n\n' +
      'View / Download Receipt:\n{{6}}\n\n' +
      'We look forward to welcoming you!\n\nThank you for choosing us.',
  },
};

// Demo guest and stay, shared by every message so the five previews read as one
// story. Hotel name and contact come from the property itself.
export function demoValues(lodge) {
  const hotel = lodge?.name || 'Your Hotel';
  const contact = lodge?.phone || lodge?.whatsappNumber || '+91 98765 43210';
  const link = 'https://your-hotel.example/public/…';
  return {
    waAutoBooking: [
      'Rahul Patil', hotel, '204 | Booking ID: BK-0042', '23 Nov 2026 12:00 PM', '25 Nov 2026 11:00 AM',
      '2000.00', '3500.00', `Download your advance receipt here: ${link}`, 'Open in Maps', contact,
    ],
    waAutoWalkin: [
      'Rahul Patil', hotel, 'BK-0042', '204', '23 Nov 2026 12:15 PM', '25 Nov 2026 12:15 PM',
      '2000.00', '3500.00', `Download your advance receipt here: ${link}`, contact,
    ],
    waAutoCancel: [
      'Rahul Patil', hotel, 'BK-0042', '204', '23 Nov 2026', '25 Nov 2026',
      'Change of plans', 'Refund: Rs 2000.00 via UPI', contact,
    ],
    waAutoBill: [hotel, 'Rahul Patil', 'BK-0042', '5500.00', '23 Nov 2026', '25 Nov 2026', link],
    waAutoReceipt: ['Rahul Patil', hotel, 'AR-0017', '2000.00', 'UPI', link],
  };
}

// The message text for one key, with the demo values dropped in.
export function previewText(key, lodge) {
  const t = TEMPLATES[key];
  const values = demoValues(lodge)[key];
  if (!t || !values) return '';
  return t.body.replace(/\{\{(\d+)\}\}/g, (_, n) => values[Number(n) - 1] ?? '');
}

export function previewLabel(key) {
  return TEMPLATES[key]?.label || '';
}
