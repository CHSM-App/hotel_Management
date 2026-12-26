// An advance receipt, shown as the real printed document in a pop-up, for the
// Sales & revenue ledger. Read-only: it only loads and displays the receipt.
import { useEffect, useState } from 'react';
import { ApiError, apiGet } from '../../lib/api';
import { getSession } from '../../lib/auth';
import AdvanceReceiptDocument from './AdvanceReceiptDocument';
import './forms.css';
import './Billing.css';

export default function LedgerReceiptView({ id, onClose }) {
  const [receipt, setReceipt] = useState(null);
  const [error, setError] = useState('');

  useEffect(() => {
    let ignore = false;
    apiGet(`/billing/advance-receipts/${id}`, { token: getSession()?.token })
      .then((r) => !ignore && setReceipt(r.receipt))
      .catch((e) => !ignore && setError(e instanceof ApiError ? e.message : 'Could not load the receipt.'));
    return () => { ignore = true; };
  }, [id]);

  useEffect(() => {
    const onKey = (e) => e.key === 'Escape' && onClose();
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [onClose]);

  return (
    <div className="glass-backdrop billing-panel__backdrop" onClick={onClose}>
      <div className="glass-panel billing-panel__modal" role="dialog" aria-modal="true" aria-label="Advance receipt" onClick={(e) => e.stopPropagation()}>
        <div className="billing-panel__bar" style={{ display: 'flex', justifyContent: 'flex-end', marginBottom: 8 }}>
          <button type="button" className="btn-secondary" onClick={onClose}>Close</button>
        </div>
        {!receipt && !error && <p>Loading the receipt…</p>}
        {error && <div className="form-banner form-banner--error">{error}</div>}
        {receipt && (
          <div className="bill-print-target">
            <AdvanceReceiptDocument receipt={receipt} lang="en" />
          </div>
        )}
      </div>
    </div>
  );
}
