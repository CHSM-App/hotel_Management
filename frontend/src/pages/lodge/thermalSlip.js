// Service tokens on a thermal roll, through the browser's
// print window — the same approach as printKot in barFormat.js, sharing its
// paper width. Run the browser with --kiosk-printing to skip
// the print dialog. The web cannot talk to a printer directly.
import { kotPaperMm } from './barFormat';

const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
const rs = (n) => `Rs. ${Number(n || 0).toFixed(2)}`;
const stamp = (iso) =>
  new Date(iso || Date.now()).toLocaleString('en-IN', {
    day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: true,
  });
const row = (left, right, cls = '') => `<div class="row ${cls}"><span>${esc(left)}</span><span>${esc(right)}</span></div>`;
const line = (text, cls = '') => (text ? `<div class="${cls}">${esc(text)}</div>` : '');

// Returns false when the browser blocked the print window.
function printSlip(title, body) {
  const mm = kotPaperMm();
  const w = window.open('', '_blank', 'width=380,height=640');
  if (!w) return false;
  w.document.write(`<html><head><title>${esc(title)}</title>
    <style>
      @page{size:${mm}mm auto;margin:0}
      *{box-sizing:border-box}
      body{font:${mm === 58 ? 12 : 13}px 'Courier New',monospace;margin:0;padding:3mm 2mm;width:${mm - 2}mm;color:#000}
      .c{text-align:center}.b{font-weight:bold}.lodge{font-size:1.2em;font-weight:bold;text-transform:uppercase;text-align:center}
      .token{font-size:3.2em;font-weight:bold;text-align:center;line-height:1.1;margin:4px 0}
      .row{display:flex;justify-content:space-between;gap:6px;margin:2px 0}
      .row span:last-child{text-align:right}
      .big{font-size:1.25em;font-weight:bold}
      .item{margin-top:4px;font-weight:bold;word-break:break-word}
      hr{border:0;border-top:1px dashed #000;margin:6px 0}
    </style></head><body>${body}</body></html>`);
  w.document.close();
  w.focus();
  w.print();
  return true;
}

export function printServiceToken(usage, lodge) {
  const people = usage.headcount > 1 ? ` x ${usage.headcount} people` : '';
  return printSlip(
    'Service token',
    `${line(lodge?.name, 'lodge')}${line(lodge?.phone && `Ph: ${lodge.phone}`, 'c')}<hr>
     <div class="c b">SERVICE TOKEN</div><div class="token">#${esc(usage.tokenNumber ?? usage.id)}</div><hr>
     ${line(`Date: ${stamp(usage.startedAt)}`)}${line(usage.serviceName, 'item')}
     ${row('Quantity:', `${usage.quantity} ${usage.unitLabel}${people}`)}
     ${row('Rate:', `${rs(usage.unitPrice)} / ${usage.unitLabel}`)}
     ${row('AMOUNT:', rs(usage.lineTotal), 'big')}<hr>
     ${line(usage.roomNumber && `Room: ${usage.roomNumber}`)}${line(usage.guestName && `Guest: ${usage.guestName}`)}
     <hr><div class="c b">This is not a bill</div>`
  );
}

