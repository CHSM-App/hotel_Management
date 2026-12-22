import { useCallback, useEffect, useState } from 'react';
import { apiGet, apiPost, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { formatPrice } from './priceFormat';
import Billing from './Billing';

// Quick pay for a restaurant tab: the total, then Cash (one tap) or UPI / Card with its
// transaction number. Discount, split, credit and room bills stay in the full bill screen.
export default function PayScreen({ lodge, tab, label, onClose }) {
  const token = getSession()?.token;
  const path = `/billing/food-tabs/${encodeURIComponent(tab)}`;
  const [preview, setPreview] = useState(null);
  const [error, setError] = useState('');
  const [method, setMethod] = useState('');
  const [reference, setReference] = useState('');
  const [busy, setBusy] = useState(false);
  const [invoice, setInvoice] = useState(null);
  const [full, setFull] = useState(false);
  const [view, setView] = useState(false);

  const load = useCallback(async () => {
    try {
      setPreview(await apiGet(`${path}/preview`, { token }));
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not load the bill.');
    }
  }, [path, token]);
  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect
    load();
  }, [load]);

  const side = preview?.isGstRegistered ? 'GST' : 'NON_GST';
  const amounts = preview ? (side === 'GST' ? preview.gst : preview.nonGst) : null;
  const total = amounts?.totalAmount ?? 0;

  const pay = async (how) => {
    setBusy(true);
    setError('');
    try {
      const data = await apiPost(
        `${path}/invoice`,
        {
          billingSide: side,
          discountAmount: preview.discountAmount ?? 0,
          collectedAmount: total,
          ...(total > 0 ? { paymentMethod: how } : {}),
          ...(how !== 'CASH' ? { paymentReference: reference.trim() } : {}),
        },
        { token }
      );
      setInvoice({ ...data.invoice, paid: total });
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not issue the bill.');
      // An order added meanwhile changes the total: show the new one.
      load();
    }
    setBusy(false);
  };

  if (full) return <Billing lodge={lodge} billNowTab={{ tab, label }} modalOnly onClose={onClose} />;
  if (view) return <Billing lodge={lodge} viewInvoiceId={invoice.id} modalOnly readOnly onClose={onClose} />;

  return (
    <div className="pay" role="dialog" aria-modal="true" aria-labelledby="payTitle" onKeyDown={(e) => e.key === 'Escape' && !busy && onClose()}>
      <div className="pay__sheet">
        <header className="pay__head">
          <h3 id="payTitle">{label}</h3>
          <button type="button" className="pay__close" onClick={onClose} disabled={busy} aria-label="Close">×</button>
        </header>
        {invoice ? (
          <>
            <p className="pay__done" role="status">✓ {formatPrice(invoice.paid)} received{invoice.invoiceNumber ? ` · Bill ${invoice.invoiceNumber}` : ''}</p>
            <button type="button" className="pay__method pay__method--main" autoFocus onClick={onClose}>Done</button>
            <button type="button" className="bar-btn" onClick={() => setView(true)}>View / print bill</button>
          </>
        ) : (
          <>
            <div className="pay__total">
              <span>To collect{amounts && side === 'GST' ? ', tax included' : ''}</span>
              <b>{preview ? formatPrice(total) : '…'}</b>
            </div>
            {error && <p className="pay__error" role="alert">{error}</p>}
            <div className="pay__methods">
              <button type="button" className="pay__method pay__method--main" autoFocus disabled={!preview || busy} onClick={() => pay('CASH')}>Cash</button>
              {['UPI', 'CARD'].map((m) => (
                <button key={m} type="button" className="pay__method" aria-pressed={method === m} disabled={!preview || busy} onClick={() => setMethod(m)}>
                  {m === 'UPI' ? 'UPI' : 'Card'}
                </button>
              ))}
            </div>
            {method && (
              <form className="pay__ref" onSubmit={(e) => { e.preventDefault(); pay(method); }}>
                <label>Transaction number<input required autoFocus maxLength={64} value={reference} onChange={(e) => setReference(e.target.value)} /></label>
                <button type="submit" className="pay__method pay__method--main" disabled={busy || !reference.trim()}>Confirm {method === 'UPI' ? 'UPI' : 'card'}</button>
              </form>
            )}
            <button type="button" className="bar-link" onClick={() => setFull(true)}>Discount, split, credit or room bill →</button>
          </>
        )}
      </div>
    </div>
  );
}
