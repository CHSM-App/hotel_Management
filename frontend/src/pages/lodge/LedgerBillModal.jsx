// One pop-up with everything about a Sales & revenue ledger bill. Details: the figures
// this ledger entry carries and the facts of its revenue head (stay, function, orders,
// bar tabs, services), every payment with date, mode and amount. Bill: the bill as it
// was issued. Accounting: the postings and the entries linked to it. Ledger-only; the
// Accounts and Billing screens are left as they are. Data: GET /ledger/bill/:type/:id.
import { useEffect, useRef, useState } from 'react';
import { ApiError, apiGet } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { formatDay } from '../../lib/accountsApi';
import LedgerBillDoc from './LedgerBillDoc';
import './LedgerBillModal.css';

const money = (v) => `${v < 0 ? '−' : ''}₹${Math.abs(Number(v) || 0).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
const r2 = (v) => Math.round((Number(v) || 0) * 100) / 100;
const time = (iso) => (iso ? new Date(iso).toLocaleString('en-IN', { day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit', hour12: true }) : '');
const clock = (iso) => (iso ? new Date(iso).toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit', hour12: true }) : '');
const word = (v) => (v ? v[0] + v.slice(1).toLowerCase().replace(/_/g, ' ') : '');
const plural = (n, one, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;
const STAY_TONE = { CHECKED_OUT: 'ok', CHECKED_IN: 'info', BOOKED: 'info', CANCELLED: 'bad', NO_SHOW: 'bad' };

const Sec = ({ title, aside, children }) => (
  <section className="lbm__sec">
    <h4><span>{title}</span>{aside && <em>{aside}</em>}</h4>
    {children}
  </section>
);
const Kv = ({ label, children }) => (children === '' || children == null || children === false ? null : <div><dt>{label}</dt><dd>{children}</dd></div>);
const RoomTag = () => <span className="lbm__tag room">On room bill</span>;

export default function LedgerBillModal({ data, tab: startTab = 'details', onOpenReceipt, hidden = false, onClose }) {
  const { sourceType, sourceId, docNo, date, party, desc, head, fig } = data;
  const [tab, setTab] = useState(startTab);
  const [sub, setSub] = useState(null); // a linked receipt/adjustment shown in place of the bill
  const [d, setD] = useState(null);
  const [error, setError] = useState('');
  const [attempt, setAttempt] = useState(0);
  const panel = useRef(null);

  useEffect(() => {
    panel.current?.focus();
    const onKey = (e) => e.key === 'Escape' && !hidden && onClose();
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [onClose, hidden]);

  useEffect(() => {
    let ignore = false;
    apiGet(`/ledger/bill/${sourceType}/${sourceId}${data.stream ? `?stream=${data.stream}` : ''}`, { token: getSession()?.token })
      .then((res) => !ignore && setD(res))
      .catch((err) => !ignore && setError(err instanceof ApiError ? err.message : 'Could not load the bill details.'));
    return () => { ignore = true; };
  }, [sourceType, sourceId, data.stream, attempt]);

  // A linked entry opens the real document: the bill for a payment taken with it, the
  // advance receipt for an advance or its adjustment. Anything else (a credit recovery,
  // say) has no document of its own, so its figures show here instead.
  const openLinked = (x) => {
    const adv = (d?.payments || []).filter((p) => p.kind === 'Advance' && p.receiptId);
    if ((x.kind === 'advadj' || x.kind === 'advin') && adv.length) {
      onOpenReceipt((adv.find((p) => Math.abs(p.amount - x.amount) < 0.01) || adv[0]).receiptId);
    } else if (x.kind === 'receipt' && x.inv) {
      setSub(null);
      setTab('bill');
    } else {
      setSub(x);
    }
  };

  const discPct = fig.disc > 0 ? Math.round((fig.disc / (fig.taxable + fig.disc)) * 10000) / 100 : 0;
  const over = fig.bal < -0.5;
  const tone = fig.st === 'Cancelled' ? 'bad' : fig.bal > 0.5 ? 'warn' : 'ok';
  const rate = Math.round(fig.rate * 100) / 100; // VAT rate for liquor, GST rate otherwise
  const gstRate = Math.round((fig.grate ?? fig.rate) * 100) / 100;
  const gstOn = !fig.vat || fig.gst > 0;
  const vatOn = fig.vat && (fig.vatTax > 0 || !fig.gst);
  const half = r2(fig.gst / 2);
  const nonTaxed = r2(fig.total - fig.taxable - fig.tax);
  const whole = d?.bill;
  const paid = d ? r2(d.payments.reduce((s, p) => s + p.amount, 0)) : 0;
  const partOfBill = whole && Math.abs(whole.total - fig.total) > 0.5;
  const shown = d && (d.rooms?.length || d.event || d.orders?.length || d.barOrders?.length || d.dishes?.length || d.services?.length);
  const extras = whole?.extraLines || [];
  const showExtras = extras.length > 0 && (d.stream === 'OTHER' || d.kind === 'BAR_BILL' || !d.stream);

  return (
    <div className="lbm__back" style={hidden ? { display: 'none' } : undefined} onClick={onClose}>
      <div ref={panel} tabIndex={-1} role="dialog" aria-modal="true" aria-labelledby="lbm-title" className="lbm" onClick={(e) => e.stopPropagation()}>
        <header className="lbm__head">
          <div className="lbm__who">
            <span className="lbm__kicker">{[head, `Bill ${docNo}`].filter(Boolean).join(' · ')}</span>
            <h3 id="lbm-title">{party || head || 'Sale'}</h3>
            <p>{[formatDay(date), fig.channel && fig.channel !== 'Direct' ? `via ${fig.channel}` : ''].filter(Boolean).join(' · ')}</p>
          </div>
          <div className="lbm__amt">
            <b>{money(fig.total)}</b>
            <span className={`lbm__pill ${tone}`}>{fig.st}</span>
          </div>
          <button type="button" className="lbm__x" aria-label="Close" onClick={onClose}>
            <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18" /></svg>
          </button>
        </header>

        {!sub && (
          <div className="lbm__tabs" role="tablist">
            {[['details', 'Details'], ['bill', 'Bill'], ['acct', 'Accounting']].map(([k, l]) => (
              <button key={k} type="button" role="tab" aria-selected={tab === k} onClick={() => setTab(k)}>{l}</button>
            ))}
          </div>
        )}

        <div className={`lbm__body${tab === 'bill' && !sub ? ' lbm__body--paper' : ''}`}>
          {sub && <LinkedView x={sub} docNo={docNo} onBack={() => setSub(null)} />}
          {!sub && !d && !error && tab !== 'bill' && <p className="lbm__state">Loading the full record…</p>}
          {!sub && error && tab !== 'bill' && <p className="lbm__state">{error} <button type="button" onClick={() => { setError(''); setAttempt((x) => x + 1); }}>Try again</button></p>}

          {!sub && tab === 'details' && (
            <>
              <dl className="lbm__fig">
                {fig.disc > 0 && <div className="disc"><dt>Discount</dt><dd>− {money(fig.disc)}</dd></div>}
                <div><dt>Taxable</dt><dd>{money(fig.taxable)}</dd></div>
                {gstOn && <div><dt>GST{gstRate ? ` @ ${gstRate}%` : ''}</dt><dd>{money(fig.gst)}</dd></div>}
                {vatOn && <div><dt>VAT{rate ? ` @ ${rate}%` : ''}</dt><dd>{money(fig.vatTax)}</dd></div>}
                <div><dt>Total</dt><dd>{money(fig.total)}</dd></div>
                <div className="good"><dt>Received</dt><dd>{money(fig.rec)}</dd></div>
                <div className={over ? 'over' : fig.bal > 0.5 ? 'due' : ''}><dt>{over ? 'Extra received' : 'Balance'}</dt><dd>{money(Math.abs(fig.bal))}</dd></div>
              </dl>

              {data.cancelled && <p className="lbm__warn">Cancelled{data.cancelReason ? `: ${data.cancelReason}` : ''}. Not counted in the totals.</p>}

              <Sec title="Ledger entry" aside={partOfBill ? `part of a ${money(whole.total)} bill` : ''}>
                <dl className="lbm__kv">
                  <Kv label="Revenue head">{head}</Kv>
                  <Kv label="Particulars">{desc}</Kv>
                  <Kv label="Booked via">{fig.channel}</Kv>
                  <Kv label="Billed by">{whole?.billedBy}</Kv>
                  <Kv label="Bill type">{whole?.side}</Kv>
                  {fig.disc > 0 && <Kv label="Before discount">{money(r2(fig.taxable + fig.disc))}</Kv>}
                  {fig.disc > 0 && <Kv label="Discount">{`− ${money(fig.disc)}${discPct ? ` (${discPct}%)` : ''}`}</Kv>}
                  {fig.disc > 0 && <Kv label="Discount reason">{whole?.discountReason}</Kv>}
                  <Kv label={fig.disc > 0 ? 'Taxable after discount' : 'Taxable value'}>{money(fig.taxable)}</Kv>
                  {vatOn && <Kv label={`VAT (state)${rate ? ` @ ${rate}%` : ''}`}>{money(fig.vatTax)}</Kv>}
                  {fig.gst > 0 && (
                    <>
                      <Kv label={`CGST @ ${r2(gstRate / 2)}%`}>{money(half)}</Kv>
                      <Kv label={`SGST @ ${r2(gstRate / 2)}%`}>{money(r2(fig.gst - half))}</Kv>
                    </>
                  )}
                  <Kv label="Tax treatment">{fig.vat ? 'State VAT, outside GST' : fig.gst > 0 ? 'GST' : 'Nil-rated / exempt'}</Kv>
                  <Kv label="SAC code">{fig.sac}</Kv>
                  <Kv label="Outside GST / round off">{Math.abs(nonTaxed) > 0.005 ? money(nonTaxed) : ''}</Kv>
                </dl>
              </Sec>

              {d?.stay && d.stream === 'ROOM' && <StaySec stay={d.stay} />}
              {d?.rooms?.map((r, i) => <RoomSec key={i} r={r} />)}

              {d?.stay && d.stream !== 'ROOM' && (
                <Sec title="Guest &amp; booking">
                  <dl className="lbm__kv">
                    <Kv label="Guest">{d.stay.guest}</Kv>
                    <Kv label="Booking no.">{d.stay.bookingNo}</Kv>
                    <Kv label="Stay">{`${formatDay(d.stay.checkIn)} → ${formatDay(d.stay.checkOut)} · ${plural(d.stay.nights, 'night')}`}</Kv>
                    <Kv label="Booked via">{d.stay.via}</Kv>
                  </dl>
                </Sec>
              )}

              {d?.event && <EventSec e={d.event} />}

              {d?.orders?.map((o) => (
                <Sec key={o.id} title={`Restaurant order ${o.no}`} aside={<>{o.onRoomBill && <RoomTag />}{o.where}</>}>
                  <dl className="lbm__kv lbm__kv--tight">
                    <Kv label="Placed">{time(o.placed)}</Kv>
                    <Kv label="Delivered">{time(o.delivered)}</Kv>
                    <Kv label="Guest">{o.guest}</Kv>
                    <Kv label="Order discount">{o.discount > 0 ? money(o.discount) : ''}</Kv>
                  </dl>
                  <ItemTable items={o.items} />
                </Sec>
              ))}

              {d?.barOrders?.map((o) => (
                <Sec key={o.id} title={`Bar order ${o.no}`} aside={<>{o.onRoomBill && <RoomTag />}{o.where}</>}>
                  <dl className="lbm__kv lbm__kv--tight">
                    <Kv label="Rung up">{time(o.placed)}</Kv>
                    <Kv label="Guest">{o.guest}</Kv>
                  </dl>
                  <ItemTable items={o.items} />
                </Sec>
              ))}

              {d?.dishes?.length > 0 && (
                <Sec title="Food served with the bar bill"><ItemTable items={d.dishes} /></Sec>
              )}

              {d?.services?.length > 0 && (
                <Sec title="Services" aside={plural(d.services.length, 'item')}>
                  {d.services.map((x, k) => (
                    <div className="lbm__row" key={k}>
                      <div>
                        <b>{x.name}{x.onRoomBill && <RoomTag />}</b>
                        <small>{[x.where, x.guest, x.unit && `${x.qty} ${x.unit.toLowerCase()}${x.qty === 1 ? '' : 's'} × ${money(x.unitPrice)}`, x.gst ? `GST ${x.gst}%` : '', x.token && `Token ${x.token}`].filter(Boolean).join(' · ')}</small>
                        {(x.from || x.to) && <small>{[x.from && `Started ${time(x.from)}`, x.to && `Done ${time(x.to)}`].filter(Boolean).join(' · ')}</small>}
                        {x.note && <small>Note: {x.note}</small>}
                      </div>
                      <span className="lbm__amount">{money(x.amount)}</span>
                    </div>
                  ))}
                </Sec>
              )}

              {showExtras && (
                <Sec title="Extra charges">
                  {extras.map((x, k) => <div className="lbm__row" key={k}><div><b>{x.label}</b></div><span className="lbm__amount">{money(x.amount)}</span></div>)}
                </Sec>
              )}

              {d && !shown && !showExtras && d.items.length > 0 && (
                <Sec title="What was billed" aside={plural(d.items.length, 'line')}>
                  {d.items.map((it, k) => (
                    <div className="lbm__row" key={k}>
                      <div><b>{it.qty ? <span className="lbm__qty">{it.qty}×</span> : null}{it.name}</b>{it.note && <small>{it.note}</small>}</div>
                      <span className="lbm__amount">{money(it.amount)}</span>
                    </div>
                  ))}
                </Sec>
              )}

              {d && (
                <Sec title="Payments" aside={d.payments.length ? plural(d.payments.length, 'receipt') : ''}>
                  {d.payments.length === 0 ? (
                    <p className="lbm__none">{whole.credit > 0 ? `No payment yet — ${money(whole.credit)} was left on credit.` : 'No payment recorded against this bill.'}</p>
                  ) : (
                    <table className="lbm__tbl">
                      <thead><tr><th>Date</th><th>Mode</th><th>Reference</th><th className="n">Amount</th></tr></thead>
                      <tbody>
                        {d.payments.map((p, i) => (
                          <tr key={i}>
                            <td>{p.date && formatDay(p.date)}</td>
                            <td>{p.method || '—'}{p.kind === 'Advance' && <span className="lbm__tag adv">Advance adjusted</span>}</td>
                            <td className="mute">{[p.doc && `${p.kind === 'Advance' ? 'Receipt' : 'Bill'} ${p.doc}`, p.reference && `Ref ${p.reference}`].filter(Boolean).join(' · ')}</td>
                            <td className="n">{money(p.amount)}</td>
                          </tr>
                        ))}
                        <tr className="lbm__sumrow"><td colSpan="3">Received on the bill</td><td className="n">{money(paid)}</td></tr>
                        {whole.credit > 0 && <tr className="lbm__sumrow due"><td colSpan="3">Left on credit</td><td className="n">{money(whole.credit)}</td></tr>}
                      </tbody>
                    </table>
                  )}
                  {d.payments.some((p) => p.kind === 'Advance') && (
                    <p className="lbm__note">Advances are deposits taken before billing. They are settled against this bill and are not counted as sales on the day they were received.</p>
                  )}
                </Sec>
              )}

              {whole && (
                <details className="lbm__more">
                  <summary>Whole bill {whole.no} · {money(whole.total)}</summary>
                  <div className="lbm__tot">
                    {whole.roomSubtotal > 0 && <div><span>Room charges</span><span>{money(whole.roomSubtotal)}</span></div>}
                    {whole.foodSubtotal > 0 && <div><span>Food{d.kind === 'BAR_BILL' ? '' : ', drinks & services'}</span><span>{money(whole.foodSubtotal)}</span></div>}
                    {d.kind === 'BAR_BILL' && whole.barSubtotal > 0 && <div><span>Drinks</span><span>{money(whole.barSubtotal)}</span></div>}
                    {whole.extraCharges > 0 && <div><span>Extra charges</span><span>{money(whole.extraCharges)}</span></div>}
                    {whole.discount > 0 && <div><span>Discount{whole.discountPercent ? ` (${whole.discountPercent}%)` : ''}</span><span>− {money(whole.discount)}</span></div>}
                    {whole.foodDiscount > 0 && <div className="mute"><span>of which on food</span><span>− {money(whole.foodDiscount)}</span></div>}
                    {whole.barDiscount > 0 && <div className="mute"><span>of which on bar</span><span>− {money(whole.barDiscount)}</span></div>}
                    {whole.cgst > 0 && <div><span>CGST</span><span>{money(whole.cgst)}</span></div>}
                    {whole.sgst > 0 && <div><span>SGST</span><span>{money(whole.sgst)}</span></div>}
                    {whole.roundOff !== 0 && <div><span>Round off</span><span>{money(whole.roundOff)}</span></div>}
                    <div className="sum"><span>Bill total</span><span>{money(whole.total)}</span></div>
                  </div>
                </details>
              )}
            </>
          )}

          {!sub && tab === 'bill' && <LedgerBillDoc type={sourceType} id={sourceId} />}

          {!sub && tab === 'acct' && (
            <>
              <Sec title="Double-entry postings" aside={`Invoice ${docNo}`}>
                <PostingTable postings={data.postings || []} />
              </Sec>
              {data.linked?.length > 0 && (
                <Sec title="Linked entries">
                  <ul className="lbm__links">
                    {data.linked.map((x, k) => (
                      <li key={k}>
                        <button type="button" onClick={() => openLinked(x)}>
                          <span>
                            <b>{x.type}{x.inv ? ` · Invoice ${x.inv}` : ''}</b>
                            <small>{x.no} · {formatDay(x.date)}{x.cancelled ? ' · cancelled' : ''}</small>
                          </span>
                          <span className="lbm__amount">{x.amount ? money(x.amount) : ''}</span>
                          <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M9 6l6 6-6 6" /></svg>
                        </button>
                      </li>
                    ))}
                  </ul>
                </Sec>
              )}
              <p className="lbm__state">Source: {sourceType === 'BAR_BILL' ? 'Bar bill' : 'Invoice'} {docNo}. Imported from billing, so changes are made there.</p>
            </>
          )}
        </div>
      </div>
    </div>
  );
}

function PostingTable({ postings }) {
  return (
    <table className="lbm__tbl">
      <thead><tr><th>Account</th><th className="n">Debit</th><th className="n">Credit</th></tr></thead>
      <tbody>
        {postings.map((p, k) => <tr key={k}><td>{p.a}</td><td className="n">{p.dr ? money(p.dr) : ''}</td><td className="n">{p.cr ? money(p.cr) : ''}</td></tr>)}
        <tr className="lbm__sumrow"><td>Total</td><td className="n">{money(postings.reduce((t, p) => t + p.dr, 0))}</td><td className="n">{money(postings.reduce((t, p) => t + p.cr, 0))}</td></tr>
      </tbody>
    </table>
  );
}

function ItemTable({ items }) {
  return (
    <table className="lbm__tbl lbm__tbl--items">
      <thead><tr><th>Item</th><th className="n">Qty</th><th className="n">Rate</th><th className="n">Amount</th></tr></thead>
      <tbody>
        {items.map((x, k) => (
          <tr key={k}><td>{x.name}{x.portion && <small>{x.portion}</small>}</td><td className="n">{x.qty}</td><td className="n">{money(x.unit)}</td><td className="n">{money(x.amount)}</td></tr>
        ))}
      </tbody>
    </table>
  );
}

function LinkedView({ x, docNo, onBack }) {
  return (
    <>
      <button type="button" className="lbm__back-btn" onClick={onBack}>← Back to bill {docNo}</button>
      <dl className="lbm__fig">
        <div><dt>Amount</dt><dd>{money(x.amount)}</dd></div>
        <div><dt>Date</dt><dd>{formatDay(x.date)}</dd></div>
        <div className={x.cancelled ? 'over' : 'good'}><dt>Status</dt><dd>{x.cancelled ? 'Cancelled' : 'Posted'}</dd></div>
      </dl>
      <Sec title={x.type}>
        <dl className="lbm__kv">
          <Kv label="Reference">{x.no}</Kv>
          <Kv label="Against invoice">{x.inv || docNo}</Kv>
          <Kv label="Customer">{x.customer}</Kv>
          <Kv label="Paid by">{x.mode}</Kv>
          <Kv label="Into account">{x.acct}</Kv>
          <Kv label="Narration">{x.desc}</Kv>
          <Kv label="Created">{x.auto ? 'Automatically from billing' : ''}</Kv>
          <Kv label="Cancelled because">{x.cancelReason}</Kv>
        </dl>
      </Sec>
      {x.postings.length > 0 && <Sec title="Double-entry postings"><PostingTable postings={x.postings} /></Sec>}
    </>
  );
}

function StaySec({ stay: st }) {
  return (
    <Sec title="Room booking" aside={<span className={`lbm__tag ${STAY_TONE[st.status] || ''}`}>{word(st.status)}</span>}>
      <div className="lbm__span">
        <div><small>Check-in</small><b>{formatDay(st.checkIn)}</b>{st.actualIn && <small>arrived {clock(st.actualIn)}</small>}</div>
        <i>{plural(st.nights, 'night')}</i>
        <div><small>Check-out</small><b>{formatDay(st.checkOut)}</b>{st.actualOut && <small>left {clock(st.actualOut)}</small>}</div>
      </div>
      <dl className="lbm__kv">
        <Kv label="Booking no.">{st.bookingNo}</Kv>
        <Kv label="Guest">{st.guest}</Kv>
        <Kv label="Persons">{st.guests ? `${plural(st.guests, 'adult')}${st.children ? ` + ${plural(st.children, 'child', 'children')}` : ''}` : ''}</Kv>
        <Kv label="Meal plan">{st.mealPlan ? word(st.mealPlan) : ''}</Kv>
        <Kv label="Booked on">{st.bookedOn ? formatDay(st.bookedOn) : ''}</Kv>
        <Kv label="Booked via">{st.via}</Kv>
        <Kv label="OTA reference">{st.extId}</Kv>
        <Kv label="Advance at booking">{st.advance > 0 ? money(st.advance) : ''}</Kv>
        <Kv label="Booking discount">{st.discount > 0 ? money(st.discount) : ''}</Kv>
        <Kv label="Refunded">{st.refund > 0 ? money(st.refund) : ''}</Kv>
        <Kv label="Cancellation fee">{st.cancelCharge > 0 ? money(st.cancelCharge) : ''}</Kv>
        <Kv label="Cancel reason">{st.cancelReason}</Kv>
      </dl>
    </Sec>
  );
}

function RoomSec({ r }) {
  const facts = [r.floor !== '' && `Floor ${r.floor}`, r.bedSize && `${word(r.bedSize)} bed`, r.bathroom && `${word(r.bathroom)} bath`, r.maxOccupancy > 0 && `sleeps ${r.maxOccupancy}`].filter(Boolean).join(' · ');
  return (
    <Sec title={`Room ${r.room}${r.category ? ` · ${r.category}` : ''}`} aside={money(r.amount)}>
      {facts && <p className="lbm__facts">{facts}</p>}
      <dl className="lbm__kv">
        <Kv label="Stay">{`${formatDay(r.from)} → ${formatDay(r.to)} · ${plural(r.nights, 'night')}`}</Kv>
        <Kv label="Rate per night">{r.rate > 0 ? money(r.rate) : ''}</Kv>
        <Kv label="Room discount">{r.discount > 0 ? money(r.discount) : ''}</Kv>
        <Kv label="Late check-out">{r.lateCharge > 0 ? `${money(r.lateCharge)}${r.lateMinutes ? ` · ${r.lateMinutes} min` : ''}` : ''}</Kv>
      </dl>
      {r.perNight.length > 0 && (
        <details className="lbm__more lbm__more--in">
          <summary>Night-by-night rates</summary>
          <table className="lbm__tbl"><tbody>
            {r.perNight.map((x) => (
              <tr key={x.date}><td>{formatDay(x.date)}<small>{x.lines.map((l) => l.label).join(' + ')}</small></td><td className="n">{money(x.total)}</td></tr>
            ))}
          </tbody></table>
        </details>
      )}
    </Sec>
  );
}

function EventSec({ e }) {
  return (
    <Sec title={e.title || 'Function'} aside={e.status ? <span className="lbm__tag">{word(e.status)}</span> : ''}>
      <dl className="lbm__kv">
        <Kv label="Event no.">{e.no}</Kv>
        <Kv label="Type">{word(e.type)}</Kv>
        <Kv label="Organiser">{e.organiser}</Kv>
        <Kv label="Venue">{e.venue ? `${e.venue}${e.capacity ? ` · up to ${e.capacity}` : ''}` : ''}</Kv>
        <Kv label="Slot">{word(e.slot)}</Kv>
        <Kv label="Starts">{time(e.start)}</Kv>
        <Kv label="Ends">{time(e.end)}</Kv>
        <Kv label="Guests">{[e.expected && `${e.expected} expected`, e.guaranteed && `${e.guaranteed} guaranteed`, e.final && `${e.final} final`].filter(Boolean).join(' · ')}</Kv>
        <Kv label="Rate">{e.rateType}</Kv>
        <Kv label="Rooms for guests">{e.rooms || ''}</Kv>
        <Kv label="Advance">{e.advance > 0 ? money(e.advance) : ''}</Kv>
        <Kv label="Discount">{e.discount > 0 ? `${money(e.discount)}${e.discountReason ? ` · ${e.discountReason}` : ''}` : ''}</Kv>
      </dl>
      {e.lines.length > 0 && (
        <table className="lbm__tbl"><tbody>
          {e.lines.map((l, k) => <tr key={k}><td>{l.label}{l.note && <small>{l.note}</small>}</td><td className="n">{money(l.amount)}</td></tr>)}
        </tbody></table>
      )}
      {(e.menuNotes || e.setupNotes || e.scheduleNotes) && (
        <dl className="lbm__kv" style={{ marginTop: 10 }}>
          <Kv label="Menu">{e.menuNotes}</Kv><Kv label="Set-up">{e.setupNotes}</Kv><Kv label="Schedule">{e.scheduleNotes}</Kv>
        </dl>
      )}
    </Sec>
  );
}
