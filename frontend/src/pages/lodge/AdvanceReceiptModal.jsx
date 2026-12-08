import { useRef, useState } from 'react';
import { apiPost, apiPostForm, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import AdvanceReceiptDocument from './AdvanceReceiptDocument';
import DownloadIcon from '../../components/DownloadIcon';
import ShareMenu from '../../components/ShareMenu';
import Req from '../../components/RequiredMark';
import {
  BILL_PDF_WIDTH,
  DEFAULT_PAPER,
  PAPER_SIZES,
  buildDocumentPdfBlob,
  printPdfBlob,
  downloadPdf,
} from './billPaper';
import { useToast } from '../../components/Toast';
import { formatPrice } from './priceFormat';
import PaymentLines from './PaymentLines';
import {
  emptyPaymentLine,
  needsPaymentReference,
  paymentLinesError,
  sumLines,
  toPaymentLines,
} from './paymentSplit';
import './forms.css';
import './Billing.css';

// Advances against a stay: what has been taken so far, and taking more.
//
// The advance entered on the booking form receipts itself — the server raises
// it the moment the money is recorded, so it is already here with its number by
// the time this opens. What this screen adds is the SECOND payment and the
// third: a guest who leaves ₹500 to hold a room in July and pays ₹500 more in
// August has taken two advances, and each is its own numbered document.
//
// Taking one here is a different act from the automatic one. There the money
// was already on the booking and the receipt only recorded it; here the money
// is arriving now, so the booking's advance goes up by what is taken.
//
// Opening it from a stay lands on the newest live receipt rather than a list,
// because most stays have exactly one and it was raised seconds ago. A stay
// that took its advance in two goes gets a picker above the document.
//
// Voiding stays here, and stays manual: an issued money document is corrected
// by a void that references it, never by deleting it or quietly re-issuing.

// What a cancelled subject's advance receipt settled to — same wording
// Billing.jsx's Bills list uses, so a kept charge and a refund read the same
// wherever they're shown. Kept local rather than imported: nothing else in
// this file shares code with Billing.jsx today, and one four-line function
// isn't worth a shared-helpers module.
function advanceSettlementLabel(receipt) {
  if (receipt.cancellationCharge > 0) return `${formatPrice(receipt.cancellationCharge)} kept`;
  if (receipt.refundAmount > 0) return `${formatPrice(receipt.refundAmount)} refunded`;
  return 'not settled';
}

function PaperSelect({ value, onChange }) {
  return (
    <label className="billing-panel__paper">
      <span className="billing-panel__paper-label">Paper</span>
      <select value={value} onChange={(e) => onChange(e.target.value)} aria-label="Paper size for printing and PDF">
        {PAPER_SIZES.map((p) => (
          <option key={p.id} value={p.id}>
            {p.label} — {p.hint}
          </option>
        ))}
      </select>
    </label>
  );
}

function LangSelect({ value, onChange }) {
  return (
    <label className="billing-panel__paper">
      <span className="billing-panel__paper-label">Language</span>
      <select value={value} onChange={(e) => onChange(e.target.value)} aria-label="Receipt masthead language">
        <option value="en">English</option>
        <option value="mr">मराठी</option>
      </select>
    </label>
  );
}

// `booking` opens the modal ready to take an advance. `initialReceipt` opens it
// on a receipt that already exists — how the bills list reprints one — in which
// case there is no form, because the money was taken long ago.
// `eventBooking` is the same modal against a function instead of a stay: the
// money is held on the event, the receipt hangs off it, and the endpoints
// differ — nothing else does.
export default function AdvanceReceiptModal({
  booking,
  eventBooking = null,
  initialReceipt = null,
  existingReceipts = [],
  onClose,
  onVoided,
  onTaken,
}) {
  const token = getSession()?.token;
  const toast = useToast();

  // The receipt on screen: a PREVIEW while the form is being filled, the issued
  // document once it exists. One piece of state because the printed sheet is
  // the same component either way — which is the point of previewing at all.
  const [receipt, setReceipt] = useState(initialReceipt);
  const [error, setError] = useState('');
  const [pdfBusy, setPdfBusy] = useState(null);
  const [pdfError, setPdfError] = useState('');
  // The take-advance form and the printed receipt below it can push a
  // failure's banner off the bottom of a short modal on a small screen — same
  // reason every other form in the app scrolls its banner into view rather
  // than relying on it already being visible.
  const errorRef = useRef(null);
  const reportError = (message) => {
    setError(message);
    requestAnimationFrame(() => {
      errorRef.current?.scrollIntoView({ block: 'center', behavior: 'smooth' });
    });
  };
  const [paperSize, setPaperSize] = useState(DEFAULT_PAPER);
  const [lang, setLang] = useState('en');
  // Taking another advance. Blank rather than pre-filled with the booking's
  // figure: that number is money already taken, and offering it again is how a
  // desk accidentally doubles a deposit.
  const [form, setForm] = useState({ amountReceived: '' });
  // An advance handed over part cash, part UPI is still ONE receipt: one
  // number, one total, several ways it arrived.
  const [payLines, setPayLines] = useState([emptyPaymentLine()]);

  // Same rule as the booking form: what was received is however much the rows
  // add up to, so there is no separate Amount box to keep in agreement with
  // them. Blank rather than "0" when nothing has been entered, so the existing
  // "enter the amount received" check still fires on an empty form.
  const updatePayLines = (next) => {
    setPayLines(next);
    setForm((f) => ({ ...f, amountReceived: sumLines(next) > 0 ? String(sumLines(next)) : '' }));
  };
  const [taking, setTaking] = useState(false);
  const [showTakeForm, setShowTakeForm] = useState(false);

  const [showVoidForm, setShowVoidForm] = useState(false);
  const [voidReason, setVoidReason] = useState('');
  const [voidError, setVoidError] = useState('');
  const [voidSubmitting, setVoidSubmitting] = useState(false);
  const voidErrorRef = useRef(null);
  const reportVoidError = (message) => {
    setVoidError(message);
    requestAnimationFrame(() => {
      voidErrorRef.current?.scrollIntoView({ block: 'center', behavior: 'smooth' });
    });
  };

  const previewRef = useRef(null);
  const captureRef = useRef(null);

  // Anything that already exists on the server — issued or since voided — is
  // past the form stage and only prints from here.
  // Opened from a booking rather than on a particular receipt, the newest live
  // one is what the desk means — most stays have exactly one, and the money for
  // it was taken seconds ago. Derived rather than selected in an effect: it is
  // a function of the list, so making it state would mean a second render and
  // one more thing that can disagree with the list it came from.
  //
  // Voided receipts are never auto-picked. A void is not what anyone means by
  // "print the receipt", and landing on one reads as the money having gone back.
  const shownReceipt = receipt ?? existingReceipts.find((r) => r.status === 'ISSUED') ?? null;

  const existing = shownReceipt?.status === 'ISSUED' || shownReceipt?.status === 'VOID';
  const issued = shownReceipt?.status === 'ISSUED';

  // The figures the header line quotes, and that everything below is measured
  // against. Read off the booking rather than a form, because the money has
  // already been taken by the time this opens.
  //
  // Declared before what derives from them: const is not hoisted, and having
  // `remaining` sit above these threw the whole modal on every render.
  //
  // A stay and a function are read through one `subject` so everything below
  // asks one shape: what it costs, what it holds, and whether it can take more.
  const subject = eventBooking
    ? {
        id: eventBooking.id,
        guestName: eventBooking.organiserName,
        advanceAmount: eventBooking.advanceAmount,
        totalPrice: eventBooking.totalAmount,
        label: eventBooking.venueName || 'Function',
        noun: 'function',
        // A cancelled function takes no money; a settled one has been billed
        // and the balance was collected on the bill.
        closed: eventBooking.status === 'CANCELLED' || eventBooking.status === 'SETTLED',
        receiptPath: `/billing/events/${eventBooking.id}/advance-receipt`,
      }
    : booking
      ? {
          id: booking.id,
          guestName: booking.guestName,
          advanceAmount: booking.advanceAmount,
          totalPrice: booking.totalPrice,
          label: booking.roomNumber ? `Room ${booking.roomNumber}` : 'Booking',
          noun: 'stay',
          closed: booking.status === 'CANCELLED',
          receiptPath: `/billing/bookings/${booking.id}/advance-receipt`,
        }
      : null;
  const noun = subject?.noun ?? 'stay';
  const alreadyHeld = Number(subject?.advanceAmount) || 0;
  // Rounded to the whole rupee, because that is what the final bill will ask
  // for and what the receipt below prints. Read raw, this line offered to take
  // 33 paise the bill would never charge, and stated a balance the receipt
  // printed underneath it as a different figure — the same stay, two amounts,
  // on one screen.
  const stayTotal = Math.round(Number(subject?.totalPrice) || 0);

  // Named on screen rather than applied silently. The line above quietly moved
  // the figure the desk quotes, and a guest handed a rupee-rounded total has to
  // be able to see where the paise went — the receipt itself prints this as its
  // own "Round off" row, and the screen that leads to it should not be the one
  // place the adjustment is invisible.
  const stayRoundOff = Math.round((stayTotal - (Number(subject?.totalPrice) || 0)) * 100) / 100;

  // What the stay still owes, and therefore the most another advance may be.
  // The server holds the same line; this is so the desk sees the ceiling rather
  // than discovering it.
  const remaining = Math.max(0, Math.round((stayTotal - alreadyHeld) * 100) / 100);

  // A cancelled stay takes no more money, and neither does one already paid up.
  // Reserved and checked-in both may — a second deposit before arrival is the
  // whole reason this exists.
  // Unbilled services on the room bill, owed on top of the stay. `remaining`
  // stays room-only, as that is the most an advance may be. A caller whose
  // booking carries no usages falls back to what the server put on a receipt.
  const servicesDue = booking?.serviceUsages
    ? booking.serviceUsages
        .filter((u) => !u.billed && u.onRoomBill && u.status === 'COMPLETED')
        .reduce((sum, u) => sum + u.amount, 0)
    : Number(existingReceipts.find((r) => r.status === 'ISSUED')?.servicesTotal) || 0;
  const stillToPay = Math.max(0, Math.round((stayTotal + servicesDue - alreadyHeld) * 100) / 100);
  const canTakeMore = Boolean(subject) && !subject.closed && remaining > 0;


  // Voided in place, never deleted — an issued money document that vanishes is
  // a gap in the series nobody can account for. The server takes the advance
  // back off the booking with it.
  const handleVoid = async (e) => {
    e.preventDefault();
    if (voidReason.trim() === '') {
      reportVoidError('Enter a reason for voiding this receipt.');
      return;
    }
    setVoidError('');
    setVoidSubmitting(true);
    try {
      const data = await apiPost(
        `/billing/advance-receipts/${shownReceipt.id}/void`,
        { reason: voidReason.trim() },
        { token }
      );
      setReceipt(data.receipt);
      setShowVoidForm(false);
      setVoidReason('');
      onVoided?.(data.receipt);
    } catch (err) {
      reportVoidError(err instanceof ApiError ? err.message : 'Could not void this receipt.');
    } finally {
      setVoidSubmitting(false);
    }
  };

  // Print, download and share build the same file the same way and differ
  // only in what they do with it, so the building — and the busy state, and
  // the one error message — lives here once. `kind` distinguishes them only
  // for the error toast: sending is the one action here with no visible trace
  // on the receipt if it fails silently, so its failure is raised the same
  // way its success is (see handleShare below).
  const runPdfAction = async (kind, deliver) => {
    setPdfError('');
    setPdfBusy(kind);
    try {
      const blob = await buildDocumentPdfBlob(captureRef.current, {
        paperSize,
        shownWidth: previewRef.current?.offsetWidth,
      });
      await deliver(blob, `${(shownReceipt.receiptNumber || 'advance-receipt').replace(/[\\/]/g, '-')}.pdf`);
    } catch (err) {
      // An aborted share sheet is the user changing their mind, not a failure.
      if (err?.name !== 'AbortError') {
        // A server refusal carries a reason worth reading — "no WhatsApp
        // number on file" and "template not approved" call for completely
        // different fixes — so a share failure keeps the server's own words
        // rather than the generic PDF message.
        const message =
          kind === 'share' && err instanceof ApiError ? err.message : 'Could not generate the receipt PDF.';
        setPdfError(message);
        if (kind === 'share') toast.show(message, 'error');
      }
    } finally {
      setPdfBusy(null);
    }
  };

  // Print is the PDF sent to the printer instead of to disk, so the printed
  // receipt is the downloaded one — see printPdfBlob for why the page's own
  // print stylesheet stopped being trusted with this.
  const handlePrint = () => runPdfAction('print', printPdfBlob);

  // Download is now only a download. It used to be shareOrDownloadPdf, which
  // opened the OS sheet where there was one — so on a tablet this button could
  // not save the file, and there was nothing else here that could. Sharing has
  // its own control beside it now, and each does the one thing it says.
  const handleDownloadPdf = () => runPdfAction('download', downloadPdf);

  // Sent straight from the server, the same way a bill is (see Billing.jsx's
  // handleShare): the PDF is uploaded, the server stores it behind a link and
  // texts that link to the guest's number through the approved SMSala
  // template, and the toast reports the provider's own verdict. It had no
  // share control at all before this — the one icon here was a download, so a
  // guest who wanted their advance receipt sent had to be mailed it by hand
  // from the desk's own downloads folder.
  const handleShare = () =>
    runPdfAction('share', async (blob, filename) => {
      const formData = new FormData();
      formData.append('receipt', blob, filename);
      const result = await apiPostForm(
        `/billing/advance-receipts/${shownReceipt.id}/share/whatsapp`,
        formData,
        { token }
      );
      toast.show(`Receipt sent on WhatsApp to ${result.phone}.`, 'success');
    });

  // Records the money AND raises its receipt, in one call. The server adds the
  // amount to the booking rather than replacing it, refuses to take the total
  // past what the stay costs, and refuses outright on a cancelled booking.
  const takeAdvance = async (e) => {
    e.preventDefault();
    const amount = Number(form.amountReceived);
    if (!Number.isFinite(amount) || amount <= 0) {
      reportError('Enter the amount received from the guest.');
      return;
    }
    // Covers the single-payment case unchanged — one line with no method is
    // still "choose how this was paid" — and every line of a split besides.
    const lineProblem = paymentLinesError(payLines);
    if (lineProblem) {
      reportError(
        payLines.length === 1 && !payLines[0].method
          ? 'Choose how the advance was paid.'
          : lineProblem
      );
      return;
    }

    setError('');
    setTaking(true);
    try {
      const data = await apiPost(
        subject.receiptPath,
        {
          amountReceived: amount,
          paymentMethod: payLines[0].method,
          // Dropped on cash: a reference typed before switching to cash would
          // otherwise file a transaction number against money that never had one.
          ...(needsPaymentReference(payLines[0].method)
            ? { paymentReference: payLines[0].reference.trim() }
            : {}),
          ...(payLines.length > 1 ? { paymentLines: toPaymentLines(payLines) } : {}),
        },
        { token }
      );
      setForm({ amountReceived: '' });
      setPayLines([emptyPaymentLine()]);
      setShowTakeForm(false);
      // Straight onto the new receipt — it is what the guest is waiting for.
      setReceipt(data.receipt);
      onTaken?.(data.receipt);
    } catch (err) {
      reportError(err instanceof ApiError ? err.message : 'Could not record this advance.');
    } finally {
      setTaking(false);
    }
  };

  // Show an earlier receipt instead of the newest, for a stay whose advance
  // arrived in more than one go.
  const showReceipt = (earlier) => {
    setReceipt(earlier);
    setError('');
  };

  return (
    <div className="glass-backdrop billing-panel__backdrop" onClick={onClose}>
      <div className="glass-panel billing-panel__modal" onClick={(e) => e.stopPropagation()}>
        <div className="billing-panel__detail-header">
          <h3>{existing ? shownReceipt.receiptNumber : 'Advance receipt'}</h3>
          <span className="billing-panel__detail-tags">
            <span className="bill-tag bill-tag--cash">
              {subject?.label ?? 'Booking'}
            </span>
            {shownReceipt?.status === 'VOID' && <span className="bill-tag bill-tag--void">Void</span>}
            <button
              type="button"
              className="modal-form__close"
              onClick={onClose}
              aria-label="Close"
              title="Close"
            >
              ×
            </button>
          </span>
        </div>

        {subject && (
          <p className="bookings-panel__hint">
            {subject.guestName} · {noun} total {formatPrice(stayTotal)}
            {stayRoundOff !== 0
              ? ` (incl. round off ${stayRoundOff > 0 ? '+' : '−'}${formatPrice(Math.abs(stayRoundOff))})`
              : ''}
            {alreadyHeld > 0 ? ` · ${formatPrice(alreadyHeld)} advance held` : ''}
            {servicesDue > 0 ? ` · services ${formatPrice(servicesDue)}` : ''}
            {stillToPay > 0 ? ` · ${formatPrice(stillToPay)} still to pay` : ' · paid in full'}
          </p>
        )}

        {/* Outside the "no receipt showing" branch on purpose. Landing straight
            on the newest receipt is what the desk wants, but a stay that took
            its advance in two goes still has to be able to reach the first one —
            and inside that branch this vanished the moment a document appeared. */}
        {existingReceipts.length > 1 && (
          <div className="chart-list">
            {existingReceipts.map((earlier) => (
              <div className="chart-row" key={earlier.id}>
                <span className="chart-row__name">
                  {earlier.receiptNumber}
                  {earlier.status === 'VOID' && ' · void'}
                </span>
                <span className="chart-row__value">
                  {formatPrice(earlier.amountReceived)}
                  <button
                    type="button"
                    className={earlier.id === shownReceipt?.id ? 'btn-accent' : 'btn-secondary'}
                    onClick={() => showReceipt(earlier)}
                  >
                    {earlier.id === shownReceipt?.id ? 'Showing' : 'Print'}
                  </button>
                </span>
              </div>
            ))}
          </div>
        )}

        {/* Receipts are raised by the server the moment an advance is taken — at
            booking, at check-in, or when an edit increases it. There is nothing
            to issue by hand, so with no receipt there is simply nothing yet. */}
        {/* Said only when the two agree. A stay can hold an advance with no
            receipt behind it — bookings taken before receipts were raised
            automatically, and the one case where the advance was larger than
            the stay and the receipt was refused — and telling that desk "no
            advance has been taken" directly under a line reading "₹2,000
            advance held" is the screen arguing with itself. */}
        {!existing && existingReceipts.length === 0 && (
          <p className="bookings-panel__hint">
            {alreadyHeld > 0
              ? `${formatPrice(alreadyHeld)} is recorded against this ${noun} but has no receipt.`
              : `No advance has been taken against this ${noun} yet.`}
          </p>
        )}
        {/* Raises the receipt for money the stay already holds, without taking it again. */}
        {!existing && existingReceipts.length === 0 && alreadyHeld > 0 && !eventBooking && !subject?.closed && (
          <button
            type="button"
            className="btn-accent"
            disabled={taking}
            onClick={async () => {
              setTaking(true);
              try {
                const data = await apiPost(`${subject.receiptPath}/held`, {}, { token });
                setReceipt(data.receipt);
                onTaken?.(data.receipt);
              } catch (err) {
                reportError(err instanceof ApiError ? err.message : 'Could not raise the receipt.');
              } finally {
                setTaking(false);
              }
            }}
          >
            Create receipt for {formatPrice(alreadyHeld)}
          </button>
        )}

        {error && (
          <div ref={errorRef} className="form-banner form-banner--error form-banner--flash">
            {error}
          </div>
        )}

        {/* Why this receipt was voided, said plainly and in the danger colour.
            The small "Void" chip up in the header said the state but never the
            reason, and the reason only appeared in the fine print at the foot
            of the printed document — so the desk had to read the receipt
            itself to find out why the money had gone back. */}
        {shownReceipt?.status === 'VOID' && (
          <div className="billing-panel__void-note" role="status">
            <span className="billing-panel__void-tag">Void</span>
            <span className="billing-panel__void-reason">
              {shownReceipt.voidReason || 'No reason recorded.'}
            </span>
          </div>
        )}

        {/* The stay or function this receipt was taken against was later
            cancelled. The receipt itself stays exactly as issued — the money
            really was taken — but opened from the Bills list there is no
            booking/eventBooking prop reaching this modal (see `subject`
            above) to otherwise say so, so it's read straight off the receipt. */}
        {shownReceipt?.cancelled && (
          <div className="billing-panel__void-note" role="status">
            <span className="billing-panel__void-tag">Cancelled</span>
            <span className="billing-panel__void-reason">
              {advanceSettlementLabel(shownReceipt)}
              {shownReceipt.cancelReason ? ` · ${shownReceipt.cancelReason}` : ''}
            </span>
          </div>
        )}

        {canTakeMore && showTakeForm && (
          <form onSubmit={takeAdvance} className="form-section">
            <div className="form-section__title">
              Advance received now
              {/* Both the amount and the payment type are refused when blank,
                  and neither control carries a visible label of its own — so
                  the mark goes on the heading that names the pair. */}
              <Req />
            </div>
            {/* The Amount box is handed to the editor rather than placed
                beside it: it keeps its spot next to the payment type on an
                ordinary advance, and moves above the list once the payment
                splits. Still one receipt either way — splitting how the money
                arrived must not burn a second serial on a single handover. */}
            <PaymentLines
              lines={payLines}
              onChange={updatePayLines}
              idPrefix="takeAdvance"
            >
              {/* The ceiling still has to be stated — the server refuses an
                  advance that would take the stay past its own total, and the
                  desk should know before it types, not after. */}
              <p className="bookings-panel__hint">Up to {formatPrice(remaining)} still to pay.</p>
            </PaymentLines>

            <div className="billing-panel__actions">
              <button
                type="button"
                className="btn-secondary"
                onClick={() => setShowTakeForm(false)}
                disabled={taking}
              >
                Back
              </button>
              <button className="btn-accent" type="submit" disabled={taking}>
                {taking ? 'Recording…' : 'Record & print receipt'}
              </button>
            </div>
          </form>
        )}

        {/* The same bar the bill carries, above the sheet for the same reason:
            the receipt is a full page, and with the controls under it printing
            meant scrolling past the whole thing to reach the button.

            Paper and language sit apart from the buttons because they govern
            two of them — Print and the download have to agree about the sheet.
            Voiding is last and a link, not a button: it is the one irreversible
            thing here and must not read as a peer of Print. */}
        {!showVoidForm && !showTakeForm && (
          <div className="bill-actions">
            {existing && (
              <div className="bill-actions__sheet">
                <PaperSelect value={paperSize} onChange={setPaperSize} />
                <LangSelect value={lang} onChange={setLang} />
              </div>
            )}
            <div className="bill-actions__buttons">
              {existing && (
                <button
                  type="button"
                  className="btn-secondary"
                  onClick={handlePrint}
                  disabled={pdfBusy !== null}
                  title={pdfBusy === 'print' ? 'Preparing…' : 'Print this receipt'}
                >
                  {pdfBusy === 'print' ? 'Preparing…' : 'Print'}
                </button>
              )}
              {existing && (
                <button
                  type="button"
                  className="btn-accent bill-actions__icon-btn"
                  onClick={handleDownloadPdf}
                  disabled={pdfBusy !== null}
                  aria-label={pdfBusy === 'download' ? 'Preparing the PDF' : 'Download this receipt as a PDF'}
                  title={pdfBusy === 'download' ? 'Preparing…' : 'Download PDF'}
                >
                  <DownloadIcon />
                </button>
              )}
              {/* Sharing, which this modal simply did not offer. The receipt is
                  the document a guest asks to be sent more often than the bill
                  is — it is proof they have already paid — and now goes out the
                  same way a bill does: the server sends the link, no download
                  and no other app to switch to. */}
              {existing && (
                <ShareMenu
                  onShare={handleShare}
                  disabled={pdfBusy !== null}
                  busy={pdfBusy === 'share'}
                  guestPhone={shownReceipt?.guestPhone}
                  label="Send this receipt to the guest on WhatsApp"
                />
              )}
              {canTakeMore && (
                <button type="button" className="btn-secondary" onClick={() => setShowTakeForm(true)}>
                  Take another advance
                </button>
              )}
              <button type="button" className="btn-secondary" onClick={onClose}>
                Done
              </button>
              {issued && (
                <button
                  type="button"
                  className="billing-panel__danger-link"
                  onClick={() => setShowVoidForm(true)}
                >
                  Void this receipt
                </button>
              )}
            </div>
          </div>
        )}

        {/* The document itself — the preview while the form is open, the issued
            receipt after. The wrapper carries the marker the print stylesheet
            keys off: the modal holds a second copy for the PDF, and only this
            one is the receipt. */}
        {shownReceipt && (
          <div className="bill-print-target">
            <AdvanceReceiptDocument ref={previewRef} receipt={shownReceipt} lang={lang} />
          </div>
        )}

        {/* What the PDF is rasterised from: the same document again, parked
            offscreen and sized at capture time to the width of the visible copy
            above — so the file shows exactly the layout the desk approved. The
            initial width matters, not just the capture-time one: a fixed box
            parked offscreen with width:auto can stretch to the viewport edge. */}
        {shownReceipt && (
          <div className="billing-panel__pdf-source" style={{ width: BILL_PDF_WIDTH }} aria-hidden="true">
            <AdvanceReceiptDocument ref={captureRef} receipt={shownReceipt} lang={lang} />
          </div>
        )}

        {pdfError && <div className="form-banner form-banner--error">{pdfError}</div>}

        {voidError && (
          <div ref={voidErrorRef} className="form-banner form-banner--error form-banner--flash">
            {voidError}
          </div>
        )}

        {existing && showVoidForm && (
          <form onSubmit={handleVoid} className="form-section">
            <div className="form-section__title">Reason for voiding</div>
            <div className="field">
              <input
                value={voidReason}
                onChange={(e) => setVoidReason(e.target.value)}
                placeholder="e.g. Advance refunded to the guest"
                autoFocus
              />
              <p className="bookings-panel__hint">
                The advance comes back off the booking, so the balance at checkout is the full amount again.
              </p>
            </div>
            <div className="billing-panel__actions">
              <button
                type="button"
                className="btn-secondary"
                onClick={() => setShowVoidForm(false)}
                disabled={voidSubmitting}
              >
                Cancel
              </button>
              <button className="btn-accent" type="submit" disabled={voidSubmitting}>
                {voidSubmitting ? 'Voiding…' : 'Void receipt'}
              </button>
            </div>
          </form>
        )}
      </div>
    </div>
  );
}
