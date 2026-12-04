// One table → a PDF to print or an Excel sheet to total. Every Accounts screen
// (ledgers, salary sheet, indirect sales) downloads exactly what is on screen
// through this, so the file can never disagree with the page.
//
//   table = {
//     title, period, lodgeName, fileName,
//     columns: [{ label, flex, money }],      // flex = relative width
//     rows:    [[cell, cell, …]],             // money cells are numbers
//     totals:  [cell, …] | null,
//   }

import { withUnicodeText } from './pdfUnicodeText';

const MARGIN = 28;
const INK = 25;
const MUTED = 115;
const RULE = 170;
const BAND = 238;
const ZEBRA = 247;

const MONEY_FORMAT = '[>=10000000]##\\,##\\,##\\,##0.00;[>=100000]##\\,##\\,##0.00;##,##0.00';

const amount = (n) => Number(n).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

function triggerDownload(blob, filename) {
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  URL.revokeObjectURL(url);
}

const safeName = (name) => String(name || 'Accounts').replace(/[\\/:*?"<>|]/g, '-');

function clip(pdf, value, width) {
  const str = String(value ?? '');
  if (!str || pdf.getTextWidth(str) <= width) return str;
  let end = str.length;
  while (end > 1 && pdf.getTextWidth(`${str.slice(0, end)}…`) > width) end -= 1;
  return `${str.slice(0, end)}…`;
}

const isNumber = (v) => typeof v === 'number' && Number.isFinite(v);

export async function downloadTableExcel(table) {
  const { default: writeXlsxFile } = await import('write-excel-file/browser');
  const bold = (value, extra = {}) => ({ value, fontWeight: 'bold', ...extra });
  const cell = (column, value) =>
    column.money && isNumber(value)
      ? { value, type: Number, format: MONEY_FORMAT, align: 'right' }
      : { value: value === '' || value == null ? null : String(value) };

  const data = [
    [bold(table.title, { fontSize: 14 })],
    [bold('Period'), { value: table.period || '' }],
    [],
    table.columns.map((c) => bold(c.label, { backgroundColor: '#E8E8E8', wrap: true, align: c.money ? 'right' : undefined })),
    ...table.rows.map((row) => table.columns.map((c, i) => cell(c, row[i]))),
  ];
  if (table.totals) {
    data.push(table.columns.map((c, i) => ({ ...cell(c, table.totals[i]), fontWeight: 'bold' })));
  }
  const workbook = await writeXlsxFile(
    [{ data, sheet: safeName(table.title).slice(0, 30), columns: table.columns.map((c) => ({ width: Math.max(10, Math.round((c.flex || 100) / 6)) })) }],
    { fontFamily: 'Calibri', fontSize: 11 }
  );
  triggerDownload(await workbook.toBlob(), `${safeName(table.fileName || table.title)}.xlsx`);
}

export async function downloadTablePdf(table) {
  const { jsPDF } = await import('jspdf');
  const pdf = withUnicodeText(new jsPDF({ unit: 'pt', format: 'a4', orientation: 'landscape' }));
  const pageWidth = pdf.internal.pageSize.getWidth();
  const pageHeight = pdf.internal.pageSize.getHeight();
  const right = pageWidth - MARGIN;
  const bottom = pageHeight - MARGIN - 16;
  const contentWidth = right - MARGIN;

  const flexTotal = table.columns.reduce((s, c) => s + (c.flex || 100), 0);
  const widths = table.columns.map((c) => ((c.flex || 100) / flexTotal) * contentWidth);
  const fontSize = table.columns.length > 9 ? 6.5 : 7.5;
  const rowHeight = fontSize + 7;

  let y = MARGIN + 4;
  const masthead = () => {
    pdf.setFont('helvetica', 'bold').setFontSize(15).setTextColor(INK);
    pdf.text(table.title, MARGIN, y);
    if (table.lodgeName) {
      pdf.setFont('helvetica', 'normal').setFontSize(9).setTextColor(MUTED);
      pdf.text(table.lodgeName, right, y, { align: 'right' });
    }
    y += 13;
    pdf.setFont('helvetica', 'normal').setFontSize(8.5).setTextColor(MUTED);
    if (table.period) pdf.text(table.period, MARGIN, y);
    y += 7;
    pdf.setDrawColor(INK).setLineWidth(1.1);
    pdf.line(MARGIN, y, right, y);
    y += 16;
  };

  const paintRow = (cells, { boldRow = false, fill = null } = {}) => {
    if (fill !== null) {
      pdf.setFillColor(fill);
      pdf.rect(MARGIN, y - rowHeight + 4, contentWidth, rowHeight, 'F');
    }
    pdf.setFont('helvetica', boldRow ? 'bold' : 'normal').setFontSize(fontSize).setTextColor(INK);
    let x = MARGIN;
    table.columns.forEach((c, i) => {
      const raw = cells[i];
      const text = c.money && isNumber(raw) ? amount(raw) : String(raw ?? '');
      const shown = clip(pdf, text, widths[i] - 5);
      if (c.money) pdf.text(shown, x + widths[i] - 2, y, { align: 'right' });
      else pdf.text(shown, x + 2, y);
      x += widths[i];
    });
  };

  const header = () => {
    pdf.setFillColor(BAND);
    pdf.rect(MARGIN, y - rowHeight + 4, contentWidth, rowHeight, 'F');
    paintRow(table.columns.map((c) => c.label), { boldRow: true });
    y += rowHeight;
  };

  masthead();
  header();

  table.rows.forEach((row, i) => {
    if (y > bottom) {
      pdf.addPage();
      y = MARGIN + 10;
      header();
    }
    paintRow(row, { fill: i % 2 === 1 ? ZEBRA : null });
    y += rowHeight;
  });

  if (table.totals) {
    if (y > bottom - rowHeight) {
      pdf.addPage();
      y = MARGIN + 10;
      header();
    }
    pdf.setDrawColor(RULE).setLineWidth(0.6);
    pdf.line(MARGIN, y - rowHeight + 3, right, y - rowHeight + 3);
    paintRow(table.totals, { boldRow: true });
  }

  const pages = pdf.internal.getNumberOfPages();
  for (let page = 1; page <= pages; page += 1) {
    pdf.setPage(page);
    pdf.setDrawColor(RULE).setLineWidth(0.5);
    pdf.line(MARGIN, pageHeight - MARGIN - 4, right, pageHeight - MARGIN - 4);
    pdf.setFont('helvetica', 'normal').setFontSize(7).setTextColor(MUTED);
    pdf.text(`${table.title} · All amounts in Rs.`, MARGIN, pageHeight - MARGIN + 6);
    pdf.text(`Page ${page} of ${pages}`, right, pageHeight - MARGIN + 6, { align: 'right' });
  }

  triggerDownload(pdf.output('blob'), `${safeName(table.fileName || table.title)}.pdf`);
}
