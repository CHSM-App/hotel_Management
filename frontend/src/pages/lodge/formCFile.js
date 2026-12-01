import { triggerDownload } from './bookingReportFile';
import { withUnicodeText } from '../../lib/pdfUnicodeText';

// Column order follows the Form C screen on indianfrro.gov.in so the sheet can be read
// straight across into it. Check against the live form before relying on the order.
const COLUMNS = [
  ['Guest name', (r) => r.guestName],
  ['Gender', (r) => r.gender],
  ['Date of birth', (r) => r.dateOfBirth],
  ['Nationality', (r) => r.nationality],
  ['Permanent address', (r) => r.homeAddress],
  ['Passport no.', (r) => r.passportNo],
  ['Passport issued at', (r) => r.passportIssuePlace],
  ['Passport issue date', (r) => r.passportIssueDate],
  ['Passport expiry', (r) => r.passportExpiry],
  ['Visa no.', (r) => r.visaNo],
  ['Visa type', (r) => r.visaType],
  ['Visa issued at', (r) => r.visaIssuePlace],
  ['Visa issue date', (r) => r.visaIssueDate],
  ['Visa expiry', (r) => r.visaExpiry],
  ['Arrived from', (r) => r.arrivedFrom],
  ['Date of arrival in India', (r) => r.arrivalDateIndia],
  ['Port of arrival', (r) => r.arrivalPort],
  ['Next destination', (r) => r.nextDestination],
  ['Purpose of visit', (r) => r.purposeOfVisit],
  ['Check-in', (r) => r.checkInDate],
  ['Check-out', (r) => r.checkOutDate],
  ['Room no.', (r) => r.roomNumber],
  ['Phone', (r) => r.guestPhone],
  ['Booking', (r) => r.bookingNumber],
];

// Everything as text: dates stay ISO yyyy-mm-dd, which the portal's pickers accept as typed.
export async function downloadFormCExcel(rows, lodge) {
  const { default: writeXlsxFile } = await import('write-excel-file/browser');
  const cell = (value, bold = false) => ({ type: String, value: value == null ? '' : String(value), fontWeight: bold ? 'bold' : undefined });
  const sheet = [
    COLUMNS.map(([h]) => cell(h, true)),
    ...rows.map((r) => COLUMNS.map(([, get]) => cell(get(r)))),
  ];
  const workbook = await writeXlsxFile(sheet, { sheet: 'Form C', fontFamily: 'Calibri', fontSize: 11 });
  const name = (lodge?.name ?? 'lodge').replace(/[^\w-]+/g, '-');
  triggerDownload(await workbook.toBlob(), `form-c-${name}-${new Date().toISOString().slice(0, 10)}.xlsx`);
}

// A printable record in the shape of a form: lettered section bars over a ruled grid of
// labelled boxes, two foreign guests per A4 page, a declaration and signature block each.
// Same data and order as the Excel. Kept as the lodge's own copy beside the portal entry.
const PDF_SECTIONS = [
  ['A', 'Particulars of the foreigner', 5, ['Guest name', 'Gender', 'Date of birth', 'Nationality', 'Phone', ['Permanent address', 5]]],
  ['B', 'Passport', 4, ['Passport no.', 'Passport issued at', 'Passport issue date', 'Passport expiry']],
  ['C', 'Visa', 5, ['Visa no.', 'Visa type', 'Visa issued at', 'Visa issue date', 'Visa expiry']],
  ['D', 'Arrival in India', 5, ['Date of arrival in India', 'Port of arrival', 'Arrived from', 'Next destination', 'Purpose of visit']],
  ['E', 'Stay at this accommodation', 4, ['Check-in', 'Check-out', 'Room no.', 'Booking']],
];

export async function downloadFormCPdf(rows, lodge) {
  const { jsPDF } = await import('jspdf');
  const pdf = withUnicodeText(new jsPDF({ unit: 'pt', format: 'a4' }));
  const get = Object.fromEntries(COLUMNS);
  const M = 36;
  const W = 595 - M * 2;
  const ROW = 29;
  const BAR = 15;
  const BLOCK = 352; // a guest block: strip, five sections, declaration and signatures
  const pages = Math.ceil(rows.length / 2);

  const pageHeader = (page) => {
    pdf.setTextColor(0).setFont('helvetica', 'bold').setFontSize(17).text('FORM C', M, M + 12);
    pdf.setFont('helvetica', 'normal').setFontSize(7.5).setTextColor(90)
      .text('Register of foreigners staying at an accommodation', M, M + 24)
      .text('Registration of Foreigners Rules, 1992 · to be reported to the FRRO within 24 hours of arrival', M, M + 34);
    pdf.setFont('helvetica', 'bold').setFontSize(10).setTextColor(0).text(lodge?.name ?? '', M + W, M + 10, { align: 'right' });
    pdf.setFont('helvetica', 'normal').setFontSize(7.5).setTextColor(90)
      .text([lodge?.address, lodge?.state].filter(Boolean).join(', ').slice(0, 100), M + W, M + 22, { align: 'right' })
      .text(`Page ${page} of ${pages}`, M + W, M + 34, { align: 'right' });
    pdf.setDrawColor(0).setLineWidth(1.2).line(M, M + 42, M + W, M + 42);
  };

  rows.forEach((row, n) => {
    const slot = n % 2;
    if (slot === 0) {
      if (n > 0) pdf.addPage();
      pageHeader(n / 2 + 1);
    }
    let y = M + 56 + slot * BLOCK;

    // Strip naming which foreigner this block is.
    pdf.setFillColor(40).rect(M, y, W, 16, 'F');
    pdf.setTextColor(255).setFont('helvetica', 'bold').setFontSize(8.5)
      .text(`FOREIGNER ${n + 1} OF ${rows.length}`, M + 6, y + 11);
    pdf.setFont('helvetica', 'normal').setFontSize(8).text(String(get['Booking']?.(row) ?? ''), M + W - 6, y + 11, { align: 'right' });
    y += 16;

    pdf.setLineWidth(0.5).setDrawColor(90);
    for (const [letter, title, COLS, fields] of PDF_SECTIONS) {
      const CELL = W / COLS;
      pdf.setFillColor(228).rect(M, y, W, BAR, 'FD');
      pdf.setTextColor(0).setFont('helvetica', 'bold').setFontSize(7.5).text(`${letter}.  ${title.toUpperCase()}`, M + 6, y + 10.5);
      y += BAR;
      let col = 0;
      for (const f of fields) {
        const [label, span] = Array.isArray(f) ? f : [f, 1];
        if (col + span > COLS) { col = 0; y += ROW; }
        const x = M + col * CELL;
        const w = CELL * span;
        pdf.setFillColor(255).rect(x, y, w, ROW, 'S');
        pdf.setFont('helvetica', 'normal').setFontSize(6.3).setTextColor(105).text(label, x + 4, y + 8.5);
        const value = pdf.splitTextToSize(String(get[label]?.(row) ?? '') || '-', w - 8).slice(0, 1);
        pdf.setFont('helvetica', 'bold').setFontSize(9.5).setTextColor(0).text(value, x + 4, y + 21);
        col += span;
      }
      y += ROW;
    }

    // Declaration and signatures.
    y += 10;
    pdf.setFont('helvetica', 'italic').setFontSize(6.8).setTextColor(90)
      .text('I declare that the particulars given above are true and correct to the best of my knowledge.', M, y);
    y += 28;
    pdf.setDrawColor(90).setLineWidth(0.5);
    pdf.line(M, y, M + 150, y).line(M + 175, y, M + 255, y).line(M + W - 170, y, M + W, y);
    pdf.setFont('helvetica', 'normal').setFontSize(6.5).setTextColor(105)
      .text('Signature of foreigner', M, y + 8)
      .text('Date', M + 175, y + 8)
      .text('Signature of manager / authorised signatory', M + W - 170, y + 8);
    if (slot === 0 && n + 1 < rows.length) pdf.setDrawColor(190).setLineDashPattern([3, 3], 0).line(M, y + 22, M + W, y + 22).setLineDashPattern([], 0);
  });
  const name = (lodge?.name ?? 'lodge').replace(/[^\w-]+/g, '-');
  triggerDownload(pdf.output('blob'), `form-c-${name}-${new Date().toISOString().slice(0, 10)}.pdf`);
}
