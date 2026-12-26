// The bill itself, as it was issued: the same BillDocument the Billing and Bar screens
// print, drawn read-only inside the ledger pop-up's Bill tab.
import { useEffect, useState } from 'react';
import { ApiError, apiGet } from '../../lib/api';
import { getSession } from '../../lib/auth';
import BillDocument from './BillDocument';
import { toBarInvoice } from './barInvoice';

export default function LedgerBillDoc({ type, id }) {
  const [invoice, setInvoice] = useState(null);
  const [error, setError] = useState('');
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    let ignore = false;
    const token = getSession()?.token;
    const load = type === 'BAR_BILL'
      ? apiGet(`/bar/bills/${id}`, { token }).then(toBarInvoice)
      : apiGet(`/billing/invoices/${id}`, { token }).then((res) => res.invoice);
    load
      .then((inv) => !ignore && setInvoice(inv))
      .catch((err) => !ignore && setError(err instanceof ApiError ? err.message : 'Could not load the bill.'));
    return () => { ignore = true; };
  }, [type, id, attempt]);

  if (error) {
    return <p className="lbm__state">{error} <button type="button" onClick={() => { setError(''); setAttempt((x) => x + 1); }}>Try again</button></p>;
  }
  if (!invoice) return <p className="lbm__state">Loading the bill…</p>;
  return (
    <div className="lbm__paper bill-print-target">
      <BillDocument invoice={invoice} lang="en" />
    </div>
  );
}
