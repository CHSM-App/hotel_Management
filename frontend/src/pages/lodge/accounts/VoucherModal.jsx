import { useState } from 'react';
import ActionModal from '../../../components/ActionModal';
import { ApiError, apiPatch, apiPost } from '../../../lib/api';
import { getSession } from '../../../lib/auth';
import { formatDay, todayIso } from '../../../lib/accountsApi';
import { formatPrice } from '../priceFormat';
import { PAYMENT_METHOD_OPTIONS } from '../paymentMethods';

const SALE_CATEGORIES = { ROOM: 'Room', EVENT: 'Event', RESTAURANT: 'Restaurant', BAR: 'Bar', OTHER: 'Other' };
// No "Customer payment": a customer paying a credit balance is recorded under
// Credit, which also reduces what they owe. No "Supplier payment": a supplier
// bill is entered and paid under Expenses, so it is counted once and reaches
// Profit & Loss.
const RECEIPT_CATEGORIES = ['Owner deposit', 'Other'];
const PAYMENT_CATEGORIES = ['Owner withdrawal', 'Other'];
const ON_CREDIT = 'CREDIT';

const TITLES = {
  SALE: ['Add sale', 'Edit sale'],
  RECEIPT: ['Add money received', 'Edit money received'],
  PAYMENT: ['Add money paid', 'Edit money paid'],
};

function categoryOptions(type, voucher) {
  if (type === 'SALE') return Object.entries(SALE_CATEGORIES);
  const base = type === 'RECEIPT' ? RECEIPT_CATEGORIES : PAYMENT_CATEGORIES;
  // An older voucher keeps the category it was saved with.
  const keys = voucher && !base.includes(voucher.category) ? [...base, voucher.category] : base;
  return keys.map((k) => [k, k]);
}

// Add, edit, receive or cancel a manual voucher: a sale, money received or money
// paid that the app never saw. `voucher` set means edit (the type cannot change).
export default function VoucherModal({ type, voucher, onClose, onSaved }) {
  const token = getSession()?.token;
  const editing = Boolean(voucher);
  const isSale = type === 'SALE';
  const [mode, setMode] = useState('form'); // form | receive | cancel
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const options = categoryOptions(type, voucher);

  const [form, setForm] = useState(() => ({
    date: voucher?.date?.slice(0, 10) || todayIso(),
    category: voucher && options.some(([k]) => k === voucher.category) ? voucher.category : options[0][0],
    partyName: voucher?.partyName || '',
    description: voucher?.description || '',
    amount: voucher ? String(voucher.amount) : '',
    taxAmount: voucher?.taxAmount != null ? String(voucher.taxAmount) : '',
    method: voucher ? voucher.paymentMethod || ON_CREDIT : isSale ? ON_CREDIT : 'CASH',
    reference: voucher?.referenceNumber || '',
  }));
  const [receive, setReceive] = useState({ paidDate: todayIso(), method: 'CASH', reference: '' });
  const [reason, setReason] = useState('');

  const go = (next) => {
    setError('');
    setMode(next);
  };
  const set = (key) => (e) => setForm((f) => ({ ...f, [key]: e.target.value }));

  const run = async (call) => {
    setBusy(true);
    setError('');
    try {
      await call();
      onSaved();
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not save that.');
    } finally {
      setBusy(false);
    }
  };

  const save = () => {
    const amount = Number(form.amount);
    if (!(amount > 0)) return setError('Enter an amount above zero.');
    const taxText = form.taxAmount.trim();
    const tax = taxText === '' ? null : Number(taxText);
    if (isSale && taxText !== '' && (!Number.isFinite(tax) || tax < 0 || tax > amount)) {
      return setError('GST must be a number from 0 up to the amount.');
    }
    const body = {
      type,
      date: form.date,
      category: form.category,
      partyName: form.partyName.trim(),
      description: form.description.trim(),
      amount,
      ...(isSale && tax != null ? { taxAmount: tax } : {}),
      ...(form.method !== ON_CREDIT ? { paymentMethod: form.method } : {}),
      referenceNumber: form.reference.trim(),
    };
    return run(() => (editing ? apiPatch(`/accounts/vouchers/${voucher.id}`, body, { token }) : apiPost('/accounts/vouchers', body, { token })));
  };

  const saveReceive = () =>
    run(() =>
      apiPost(
        `/accounts/vouchers/${voucher.id}/receive`,
        { paidDate: receive.paidDate, paymentMethod: receive.method, referenceNumber: receive.reference.trim() },
        { token }
      )
    );

  const saveCancel = () => {
    if (!reason.trim()) return setError('Say why this voucher is cancelled.');
    return run(() => apiPost(`/accounts/vouchers/${voucher.id}/cancel`, { reason: reason.trim() }, { token }));
  };

  const awaitingPayment = editing && isSale && !voucher.paymentMethod && !voucher.paidDate && voucher.status === 'ACTIVE';

  if (mode === 'receive') {
    return (
      <ActionModal
        open
        tone="success"
        title="Receive payment"
        message={`${formatPrice(voucher.amount)} left on credit${voucher.partyName ? ` by ${voucher.partyName}` : ''}.`}
        confirmLabel="Record payment"
        cancelLabel="Back"
        busy={busy}
        error={error}
        onConfirm={saveReceive}
        onCancel={() => go('form')}
      >
        <div className="acc-form">
          <div className="acc-form__row">
            <div className="field">
              <label htmlFor="vr-date">Date received</label>
              <input id="vr-date" type="date" min={voucher.date?.slice(0, 10)} max={todayIso()} value={receive.paidDate} onChange={(e) => setReceive({ ...receive, paidDate: e.target.value })} />
            </div>
            <div className="field">
              <label htmlFor="vr-method">Paid by</label>
              <select id="vr-method" value={receive.method} onChange={(e) => setReceive({ ...receive, method: e.target.value })}>
                {PAYMENT_METHOD_OPTIONS.map(([key, label]) => (
                  <option key={key} value={key}>{label}</option>
                ))}
              </select>
            </div>
          </div>
          <div className="field">
            <label htmlFor="vr-ref">Reference number (optional)</label>
            <input id="vr-ref" value={receive.reference} onChange={(e) => setReceive({ ...receive, reference: e.target.value })} />
          </div>
        </div>
      </ActionModal>
    );
  }

  if (mode === 'cancel') {
    return (
      <ActionModal
        open
        tone="danger"
        title="Cancel this voucher?"
        message="It stays in the book, marked cancelled, and no longer counts in any total."
        confirmLabel="Cancel voucher"
        cancelLabel="Keep it"
        busy={busy}
        error={error}
        onConfirm={saveCancel}
        onCancel={() => go('form')}
      >
        <div className="acc-form">
          <div className="field">
            <label htmlFor="vc-reason">Reason</label>
            <input id="vc-reason" maxLength={200} value={reason} onChange={(e) => setReason(e.target.value)} />
          </div>
        </div>
      </ActionModal>
    );
  }

  return (
    <ActionModal
      open
      tone="brand"
      title={TITLES[type][editing ? 1 : 0]}
      message={editing ? voucher.voucherNo : undefined}
      confirmLabel={editing ? 'Save changes' : 'Save'}
      busy={busy}
      error={error}
      dismissOnBackdrop={false}
      onConfirm={save}
      onCancel={onClose}
    >
      <div className="acc-form">
        <div className="acc-form__row">
          <div className="field">
            <label htmlFor="v-date">Date</label>
            <input id="v-date" type="date" max={todayIso()} value={form.date} onChange={set('date')} />
          </div>
          <div className="field">
            <label htmlFor="v-cat">Category</label>
            <select id="v-cat" value={form.category} onChange={set('category')}>
              {options.map(([key, label]) => (
                <option key={key} value={key}>{label}</option>
              ))}
            </select>
          </div>
        </div>
        <div className="field">
          <label htmlFor="v-party">{isSale ? 'Customer' : type === 'RECEIPT' ? 'Received from' : 'Paid to'}</label>
          <input id="v-party" maxLength={150} value={form.partyName} onChange={set('partyName')} />
        </div>
        <div className="field">
          <label htmlFor="v-desc">Description</label>
          <input id="v-desc" maxLength={300} value={form.description} onChange={set('description')} />
        </div>
        <div className="acc-form__row">
          <div className="field">
            <label htmlFor="v-amount">Amount</label>
            <input id="v-amount" type="number" min="0" step="0.01" inputMode="decimal" value={form.amount} onChange={set('amount')} />
          </div>
          {isSale && (
            <div className="field">
              <label htmlFor="v-tax">GST inside the amount (optional)</label>
              <input id="v-tax" type="number" min="0" step="0.01" inputMode="decimal" value={form.taxAmount} onChange={set('taxAmount')} />
            </div>
          )}
        </div>
        <div className="acc-form__row">
          <div className="field">
            <label htmlFor="v-method">{isSale ? 'Paid by' : type === 'RECEIPT' ? 'Received by' : 'Paid by'}</label>
            <select id="v-method" value={form.method} onChange={set('method')} disabled={editing && Boolean(voucher.paidDate)}>
              {isSale && <option value={ON_CREDIT}>On credit (not paid yet)</option>}
              {PAYMENT_METHOD_OPTIONS.map(([key, label]) => (
                <option key={key} value={key}>{label}</option>
              ))}
            </select>
          </div>
          <div className="field">
            <label htmlFor="v-ref">Reference (optional)</label>
            <input id="v-ref" maxLength={80} value={form.reference} onChange={set('reference')} />
          </div>
        </div>

        {editing && voucher.paidDate && (
          <p className="acc-form__note">
            Received on {formatDay(voucher.paidDate)}
            {voucher.paidMethod ? ` by ${voucher.paidMethod.replace('_', ' ').toLowerCase()}` : ''}.
          </p>
        )}

        {editing && (voucher.history || []).length > 0 && (
          <div>
            <p className="acc-form__note"><strong>Earlier versions</strong></p>
            <ul className="acc-form__history">
              {voucher.history.map((h, i) => (
                <li key={i}>
                  {formatDay(h.changedAt)} — {formatDay(h.date)} · {formatPrice(h.amount)}
                  {h.partyName ? ` · ${h.partyName}` : ''} · {h.category}
                </li>
              ))}
            </ul>
          </div>
        )}

        {editing && (
          <div className="acc-heading__end">
            {awaitingPayment && (
              <button type="button" className="btn-secondary" onClick={() => go('receive')}>
                Receive payment
              </button>
            )}
            <button type="button" className="btn-danger" onClick={() => go('cancel')}>
              Cancel this voucher
            </button>
          </div>
        )}
      </div>
    </ActionModal>
  );
}
