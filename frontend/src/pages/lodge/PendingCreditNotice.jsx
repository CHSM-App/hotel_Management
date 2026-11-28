import { useEffect, useState } from 'react';
import { apiGet } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { formatPrice } from './priceFormat';
import { getCreditOpener } from './pendingCreditLink';
import './PendingCreditNotice.css';

const last10 = (s) => String(s ?? '').replace(/\D/g, '').slice(-10);

// Whether the signed-in user may open the Credit page, asked once and remembered: the link is only offered
// to someone it would work for.
let canOpenCreditPromise = null;
const canOpenCredit = () => {
  canOpenCreditPromise ??= apiGet('/me', { token: getSession()?.token })
    .then((me) => (me?.user?.permissions ?? []).includes('credit.manage'))
    .catch(() => false);
  return canOpenCreditPromise;
};

// A returning customer who still owes money from earlier bills: said at the moment of booking, once the
// mobile number is complete, so the desk can raise it before taking on more. Nothing is shown for a number
// with no credit account, or with nothing outstanding. Quiet if the lookup is not allowed or fails.
export default function PendingCreditNotice({ phone }) {
  const p = last10(phone);
  const [found, setFound] = useState(null); // {phone, party}
  const [canOpen, setCanOpen] = useState(false);

  useEffect(() => {
    if (p.length !== 10) return undefined;
    let live = true;
    apiGet(`/credit/parties?q=${p}`, { token: getSession()?.token })
      .then((data) => {
        if (!live) return;
        const hit = (data.parties ?? []).find((r) => last10(r.phone) === p);
        setFound({ phone: p, party: hit ?? null });
      })
      .catch(() => live && setFound(null));
    return () => {
      live = false;
    };
  }, [p]);

  const party = found?.phone === p ? found.party : null;
  const owes = Boolean(party) && Number(party.outstanding) > 0;

  useEffect(() => {
    if (!owes) return undefined;
    let live = true;
    canOpenCredit().then((ok) => live && setCanOpen(ok));
    return () => {
      live = false;
    };
  }, [owes]);

  if (!owes) return null;
  const amount = `Pending credit: ${formatPrice(party.outstanding)}`;
  return (
    <div className="pending-credit" role="alert">
      {canOpen ? (
        <a
          className="pending-credit__link"
          href={`${window.location.pathname}?section=credit&party=${party.id}`}
          title="Open this customer's credit statement"
          onClick={(e) => {
            const openFromForm = getCreditOpener();
            if (!openFromForm) return;
            e.preventDefault();
            openFromForm(party.id);
          }}
        >
          {amount} <span aria-hidden="true">›</span>
        </a>
      ) : (
        <strong>{amount}</strong>
      )}
      <span>
        {party.name} still owes this from earlier bills
        {Number(party.overdue) > 0 ? `, ${formatPrice(party.overdue)} of it overdue` : ''}. Ask for it before taking this booking.
      </span>
    </div>
  );
}
