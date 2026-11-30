import { useState } from 'react';
import { createPortal } from 'react-dom';
import BillDocument from './BillDocument';
import DownloadIcon from '../../components/DownloadIcon';
import { BillLangSelect, PaperSelect } from './BillSelects';
import useMeasuredHeight from './useMeasuredHeight';
import { BILL_PDF_WIDTH, DEFAULT_PAPER, buildDocumentPdfBlob, downloadPdf, printPdfBlob } from './billPaper';
import { toBarInvoice } from './barInvoice';
import './Billing.css';

// An issued bar bill, opened the way a restaurant bill opens: paper and language,
// Print and PDF above the document itself.
export default function BarBillModal({ bill, onClose }) {
  const invoice = toBarInvoice(bill);
  const [attachPreview, previewHeight, previewNode] = useMeasuredHeight();
  const [attachBill, , billNode] = useMeasuredHeight();
  const [paperSize, setPaperSize] = useState(DEFAULT_PAPER);
  const [lang, setLang] = useState('en');
  const [busy, setBusy] = useState(null);
  const [error, setError] = useState('');

  const run = async (kind, deliver) => {
    setError('');
    setBusy(kind);
    try {
      const blob = await buildDocumentPdfBlob(billNode, { paperSize, shownWidth: previewNode?.offsetWidth });
      await deliver(blob, `Bar-bill-${bill.billNumber}.pdf`);
    } catch {
      setError('Could not generate the bill PDF.');
    } finally {
      setBusy(null);
    }
  };

  return createPortal(
    <div className="glass-backdrop billing-panel__backdrop" onClick={onClose}>
      <div className="glass-panel billing-panel__modal billing-steps" onClick={(e) => e.stopPropagation()}>
        <div className="billing-steps__pane">
          <div className="billing-panel__detail-header">
            <h3>{bill.billNumber}</h3>
            <span className="billing-panel__detail-tags">
              <span className="bar-chip bar-chip--brand">Bar</span>
              <button type="button" className="bill-close" onClick={onClose} aria-label="Close">×</button>
            </span>
          </div>
          <div className="bill-actions">
            <div className="bill-actions__sheet">
              <PaperSelect value={paperSize} onChange={setPaperSize} />
              <BillLangSelect value={lang} onChange={setLang} />
            </div>
            <div className="bill-actions__buttons">
              <button type="button" className="btn-secondary" onClick={onClose}>Done</button>
              <button type="button" className="btn-secondary" disabled={busy !== null} onClick={() => run('print', printPdfBlob)}>
                {busy === 'print' ? 'Preparing…' : 'Print'}
              </button>
              <button type="button" className="btn-accent bill-actions__icon-btn" disabled={busy !== null} onClick={() => run('download', downloadPdf)} aria-label="Download this bill as a PDF" title="Download PDF">
                <DownloadIcon />
              </button>
            </div>
          </div>
          {error && <div className="form-banner form-banner--error">{error}</div>}
          <div className="bill-print-target" style={previewHeight ? { '--bill-preview-h': `${previewHeight}px` } : undefined}>
            <BillDocument ref={attachPreview} invoice={invoice} lang={lang} />
          </div>
          {/* Offscreen copy the PDF is captured from. */}
          <div className="billing-panel__pdf-source" style={{ width: BILL_PDF_WIDTH }} aria-hidden="true">
            <BillDocument ref={attachBill} invoice={invoice} lang={lang} />
          </div>
        </div>
      </div>
    </div>,
    document.body
  );
}
