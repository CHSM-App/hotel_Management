import { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { apiGet, apiPost } from '../../lib/api';
import PageLoader from '../../components/PageLoader';
import PaymentLines from './PaymentLines';
import ExtraChargesEditor from './ExtraChargesEditor';
import { cleanExtras } from './extraCharges';
import CreditSection from './CreditSection';
import { creditAmountOf, creditError, emptyCredit, toCreditPayload } from './creditShared';
import BarAddToRoom from './BarAddToRoom';
import { Field, Note } from './BarBits';
import { emptyPaymentLine, sumLines } from './paymentSplit';
import { barToken, errText } from './barFormat';
import BarBillModal from './BarBillModal';
import BillDocument from './BillDocument';
import { toBarInvoice } from './barInvoice';
import { formatPrice } from './priceFormat';
import './forms.css';
import './chartSections.css';
import './Billing.css';
import './Bar.css';

// The bar's "Issue Bill" popup, laid out like the restaurant one. Open bar orders are
// grouped per table, room or counter order; `pickKey` says which group is billed.
export default function BarBilling({ pickKey, onClose }) {
  const token = barToken();
  const [tabs, setTabs] = useState(null);
  const [taxPercent, setTaxPercent] = useState(0);
  const [lodge, setLodge] = useState(null);
  const [picked, setPicked] = useState(null);
  const [lines, setLines] = useState([emptyPaymentLine()]);
  // Part or all of the bill left to be paid later; see CreditSection.
  const [credit, setCredit] = useState(emptyCredit);
  const [customer, setCustomer] = useState('');
  const [discount, setDiscount] = useState('');
  // Free-text extras ("Ice", 250): billed with the drinks, at the bar's tax rate.
  const [extraRows, setExtraRows] = useState([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [bill, setBill] = useState(null);
  const [toRoom, setToRoom] = useState(false);
  const [note, setNote] = useState('');
  const [version, setVersion] = useState(0);
  const reload = () => setVersion((v) => v + 1);
  const pickedOnce = useRef(false);
  const [previewOpen, setPreviewOpen] = useState(false);

  const pick = (tab) => {
    setPicked(tab);
    setCustomer(tab.guestName || '');
    setLines([{ ...emptyPaymentLine(), amount: String(tab.subtotal) }]);
    setCredit(emptyCredit());
    setDiscount('');
    setExtraRows([]);
    setError('');
    setToRoom(false);
    setBill(null);
  };

  useEffect(() => {
    let live = true;
    Promise.all([apiGet('/bar/tabs', { token }), apiGet('/bar/settings', { token })])
      .then(([t, s]) => {
        if (!live) return;
        setTabs(t.tabs);
        setTaxPercent(s.taxPercent);
        setLodge(t.lodge ?? null);
        // Arrived from "Issue bill" on an order card: open that tab straight away.
        const wanted = pickKey && t.tabs.find((x) => x.key === pickKey);
        if (wanted && !pickedOnce.current) {
          pickedOnce.current = true;
          pick(wanted);
        }
      })
      .catch((e) => live && setError(errText(e, 'Could not load bar bills.')));
    return () => {
      live = false;
    };
  }, [token, version, pickKey]);


  const extras = cleanExtras(extraRows);
  const extrasTotal = Math.round(extras.reduce((s, c) => s + c.amount, 0) * 100) / 100;
  // Extras are part of the drinks side; everything below prices off `gross`.
  const gross = picked ? Math.round((picked.subtotal + extrasTotal) * 100) / 100 : 0;
  const drinksTotal = picked ? picked.items.reduce((s, i) => s + i.lineTotal, 0) + extrasTotal : 0;
  const foodTotal = picked ? picked.foodItems.reduce((s, f) => s + f.lineTotal, 0) : 0;
  // What the desk takes off, never more than the bill; drinks and food give it up in proportion.
  const off = picked ? Math.min(Math.max(Math.round((Number(discount) || 0) * 100) / 100, 0), gross) : 0;
  const total = picked ? Math.round((gross - off) * 100) / 100 : 0;
  const netDrinks = picked && gross > 0 ? (drinksTotal * total) / gross : 0;
  const tax = Math.round((netDrinks - netDrinks / (1 + taxPercent / 100)) * 100) / 100;
  // What goes on credit, and so what the payment rows must add up to.
  const creditAmt = picked ? creditAmountOf(credit, total) : 0;
  const payDue = Math.round((total - creditAmt) * 100) / 100;
  const noPay = Boolean(picked) && payDue <= 0.009;
  const paid = picked && !noPay ? sumLines(lines) : 0;
  const diff = picked ? Math.round((payDue - paid) * 100) / 100 : 0;

  const changeExtras = (rows) => {
    setExtraRows(rows);
    // One payment row simply follows the new total.
    if (lines.length === 1) {
      const g = Math.round((picked.subtotal + cleanExtras(rows).reduce((s, c) => s + c.amount, 0)) * 100) / 100;
      const n = Math.min(Math.max(Number(discount) || 0, 0), g);
      const newTotal = Math.round((g - n) * 100) / 100;
      const due = Math.round((newTotal - creditAmountOf(credit, newTotal)) * 100) / 100;
      setLines([{ ...lines[0], amount: due > 0 ? String(due) : '' }]);
    }
  };

  const changeDiscount = (v) => {
    setDiscount(v);
    // One payment row simply follows the new total.
    if (lines.length === 1) {
      const n = Math.min(Math.max(Number(v) || 0, 0), gross);
      const newTotal = Math.round((gross - n) * 100) / 100;
      const due = Math.round((newTotal - creditAmountOf(credit, newTotal)) * 100) / 100;
      setLines([{ ...lines[0], amount: due > 0 ? String(due) : '' }]);
    }
  };

  const changeCredit = (next) => {
    setCredit(next);
    if (lines.length === 1) {
      const due = Math.round((total - creditAmountOf(next, total)) * 100) / 100;
      setLines([{ ...lines[0], amount: due > 0 ? String(due) : '' }]);
    }
  };

  const issue = async () => {
    setError('');
    const creditProblem = creditError(credit, total);
    if (creditProblem) return setError(creditProblem);
    if (!noPay && lines.some((l) => !l.method || !(Number(l.amount) > 0))) return setError('Choose a payment type and amount for every row.');
    if (Math.abs(diff) > 0.009) return setError(`Payments add up to ${formatPrice(paid)}, but the bill is ${formatPrice(total)}.`);
    setBusy(true);
    try {
      const made = await apiPost(
        '/bar/bills',
        {
          orderIds: picked.orderIds,
          customerName: customer || null,
          ...(off > 0 ? { discountAmount: off } : {}),
          ...(extras.length ? { extraCharges: extras } : {}),
          payments: noPay ? [] : lines.map((l) => ({ method: l.method, amount: Number(l.amount), reference: l.reference || null })),
          ...(creditAmt > 0 ? { credit: toCreditPayload(credit, creditAmt) } : {}),
        },
        { token }
      );
      setBill(made);
      setPicked(null);
      reload();
    } catch (e) {
      setError(errText(e, 'Could not issue the bill.'));
      reload();
    } finally {
      setBusy(false);
    }
  };

  if (bill) return <BarBillModal bill={bill} onClose={onClose} />;

  const rows = picked
    ? [
        ...picked.items.map((i) => ({ key: `d${i.id}`, name: `${i.name} · ${i.size}`, qty: i.quantity, total: i.lineTotal })),
        ...picked.foodItems.map((f) => ({ key: `f${f.id}`, name: `${f.name}${f.portion ? ` · ${f.portion}` : ''}`, qty: f.quantity, total: f.lineTotal, food: true })),
      ]
    : [];
  const line = (name, size, quantity, lineTotal) => ({ name, size, quantity, unitPrice: lineTotal / quantity, lineTotal });
  // The bill as it would print; number and date are stamped on at issue.
  const draft =
    picked && previewOpen
      ? toBarInvoice({
          status: 'PREVIEW',
          lodge,
          tableLabel: picked.label,
          customerName: customer,
          customerPhone: picked.guestPhone,
          items: [
            ...picked.items.map((i) => line(i.name, i.size, i.quantity, i.lineTotal)),
            ...picked.foodItems.map((f) => line(f.name, f.portion, f.quantity, f.lineTotal)),
            ...extras.map((c) => line(c.label, '', 1, c.amount)),
          ],
          subtotal: gross,
          discountAmount: off,
          taxPercent,
          taxAmount: tax,
          total,
          payments: noPay ? [] : lines.filter((l) => l.method).map((l) => ({ ...l, amount: Number(l.amount) })),
          creditAmount: creditAmt,
        })
      : null;

  return createPortal(
    <div className="glass-backdrop billing-panel__backdrop" onClick={() => !busy && onClose()}>
      <div className="glass-panel billing-panel__modal billing-steps" onClick={(e) => e.stopPropagation()}>
        <div className="billing-steps__pane">
          <div className="issue-bill__head">
            <span className="issue-bill__icon" aria-hidden="true">
              <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
                <path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z" />
                <path d="M14 3v5h5M9 13h6M9 17h4" />
              </svg>
            </span>
            <div className="issue-bill__titles">
              <h3>Issue Bill</h3>
              <p>Review charges and collect payment</p>
            </div>
            <button type="button" className="bill-close" onClick={onClose} disabled={busy} aria-label="Close">×</button>
          </div>

          {!tabs && !error && <PageLoader inline label="Loading" />}
          {note && <Note kind="ok">✓ {note}</Note>}
          {tabs && !picked && !note && <div className="form-banner form-banner--info">There is nothing left to bill on this order.</div>}
          {error && !picked && <div className="form-banner form-banner--error">{error}</div>}

          {picked && (
            <>
              <div className="form-section">
                <div className="form-section__title">{picked.label}</div>
                <div className="chart-list">
                  {rows.map((r) => (
                    <div className="chart-row" key={r.key}>
                      <span className="chart-row__name">
                        {r.name}
                        <span className="chart-row__dates">{r.qty} × {formatPrice(r.total / r.qty)}{r.food ? ' · Food' : ''}</span>
                      </span>
                      <span className="chart-row__value">{formatPrice(r.total)}</span>
                    </div>
                  ))}
                </div>
              </div>

              <div className="form-section issue-bill__breakdown">
                <div className="form-section__title">Bill breakdown</div>
                <div className="sim-result">
                  <div className="issue-bill__thead"><span>Description</span><span>Amount</span></div>
                  {drinksTotal - extrasTotal > 0 && <div className="sim-result__line"><span>Drinks</span><span>{formatPrice(drinksTotal - extrasTotal)}</span></div>}
                  {foodTotal > 0 && <div className="sim-result__line"><span>Food (GST added on the bill if registered)</span><span>{formatPrice(foodTotal)}</span></div>}
                  {extras.map((c, i) => <div className="sim-result__line sim-result__line--part" key={`x${i}`}><span>{c.label}</span><span>{formatPrice(c.amount)}</span></div>)}
                  {off > 0 && <div className="sim-result__line"><span>Discount</span><span>-{formatPrice(off)}</span></div>}
                  {drinksTotal > 0 && <div className="sim-result__line"><span>Includes drinks tax ({taxPercent}%)</span><span>{formatPrice(tax)}</span></div>}
                  <div className="bar-total"><span className="bar-strong">Total</span><b>{formatPrice(total)}</b></div>
                </div>
              </div>

              {!toRoom && (
                <div className="bar">
                  <Field label="Customer name (optional)">
                    <input value={customer} onChange={(e) => setCustomer(e.target.value)} />
                  </Field>
                  <ExtraChargesEditor rows={extraRows} onChange={changeExtras} />
                  <Field label="Discount (optional)">
                    <input type="number" min="0" step="1" inputMode="decimal" placeholder="₹ 0" value={discount} onChange={(e) => changeDiscount(e.target.value)} />
                  </Field>
                {/* Pay later first, as in room billing: what goes on credit sets what is left to collect. */}
                <div className="bar-pay-box">
                  <CreditSection value={credit} onChange={changeCredit} due={total} token={token} idPrefix="barCredit" prefillName={customer || picked.guestName || ''} prefillPhone={picked.guestPhone || ''} />
                </div>
                {/* Nothing to collect when it is all on credit; the credit box already says so. */}
                {!noPay && (
                  <div className="bar-pay-box">
                    <div className="bar-strong">Payment collection · {formatPrice(payDue)}</div>
                    <PaymentLines lines={lines} onChange={setLines} idPrefix="bar" required />
                    {Math.abs(diff) > 0.009 && (
                      <div className="bar-muted">
                        {diff > 0 ? `${formatPrice(diff)} still to collect` : `${formatPrice(-diff)} over what is due now`}
                      </div>
                    )}
                  </div>
                )}
                </div>
              )}

              {!toRoom && (
                <details className="form-section--collapsible billing-panel__bill-preview" onToggle={(e) => setPreviewOpen(e.currentTarget.open)}>
                  <summary>Preview bill</summary>
                  {draft && (
                    <>
                      <p className="billing-panel__hint">The number and date are stamped on when it is issued. Food GST is worked out then too.</p>
                      <div className="bill-print-target">
                        <BillDocument invoice={draft} />
                      </div>
                    </>
                  )}
                </details>
              )}

              {error && <div className="form-banner form-banner--error">{error}</div>}
              {toRoom ? (
                // Posting to a room instead of billing here: no payment, no Issue bill.
                <BarAddToRoom
                  primary
                  orderIds={picked.orderIds}
                  fixedRoom={picked.source === 'ROOM' && picked.roomId && picked.bookingId ? { roomId: picked.roomId, bookingId: picked.bookingId, roomNumber: String(picked.label).replace(/^Room\s*/, ''), guestName: picked.guestName } : null}
                  onCancel={() => setToRoom(false)}
                  onDone={(msg) => { setToRoom(false); setPicked(null); setNote(msg); reload(); }}
                />
              ) : (
                <div className="billing-panel__actions issue-bill__foot">
                  <button type="button" className="btn-secondary" onClick={onClose} disabled={busy}>Cancel</button>
                  <span className="issue-bill__foot-spacer" />
                  <button type="button" className="btn-secondary" onClick={() => setToRoom(true)}>Add to room bill</button>
                  <button type="button" className="btn-accent" disabled={busy} onClick={issue}>
                    {busy ? 'Issuing…' : `Issue bill · ${formatPrice(total)}`}
                  </button>
                </div>
              )}
            </>
          )}
        </div>
      </div>
    </div>,
    document.body
  );
}
