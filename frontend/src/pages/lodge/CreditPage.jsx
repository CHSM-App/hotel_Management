import { useEffect, useMemo, useState } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { apiGet, apiPost, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { formatPrice } from './priceFormat';
import PageLoader from '../../components/PageLoader';
import './forms.css';
import './CreditPage.css';

const METHODS = [
  ['CASH', 'Cash'],
  ['UPI', 'UPI'],
  ['CARD', 'Card'],
  ['CHEQUE', 'Cheque'],
  ['BANK_TRANSFER', 'Bank transfer'],
];
const SOURCE = { ROOM: 'Room', FOOD: 'Restaurant', BAR: 'Bar', EVENT: 'Event', SERVICE: 'Service' };
const BUCKETS = [
  ['current', 'Not due'],
  ['d1_30', '1–30 days'],
  ['d31_60', '31–60'],
  ['d61_90', '61–90'],
  ['d90plus', '90+'],
];

const fmtDate = (v) => {
  if (!v) return '—';
  const d = new Date(v);
  return Number.isNaN(d.getTime()) ? '—' : d.toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' });
};
const initialsOf = (name) =>
  String(name ?? '')
    .trim()
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((w) => w[0].toUpperCase())
    .join('') || '?';
const errText = (e, fallback) => (e instanceof ApiError ? e.message : fallback);

// Credit accounts: everyone who has been given a bill to pay later, what they owe, and the payments
// received. Bills reach here from any billing screen (Rooms, Restaurant, Bar, Events) via "Put on credit".
export default function CreditPage() {
  const token = getSession()?.token;
  const [parties, setParties] = useState(null);
  const [aging, setAging] = useState(null);
  const [month, setMonth] = useState(null);
  const [q, setQ] = useState('');
  const [error, setError] = useState('');
  // ?party=<id> opens that customer's statement straight away: the pending-credit notice on the booking form
  // links here.
  const [searchParams, setSearchParams] = useSearchParams();
  const navigate = useNavigate();
  // ?back=<query> is where the statement was opened from (a booking being taken); Back returns there.
  const backTo = searchParams.get('back');
  const [openId, setOpenId] = useState(() => Number(searchParams.get('party')) || null);
  const [view, setView] = useState('accounts');
  const [filter, setFilter] = useState('all');

  const [version, setVersion] = useState(0);

  useEffect(() => {
    let live = true;
    Promise.all([apiGet('/credit/parties?includeInactive=true', { token }), apiGet('/credit/reports/outstanding', { token }), apiGet('/credit/reports/summary', { token })])
      .then(([p, a, m]) => {
        if (!live) return;
        setParties(p.parties);
        setAging(a);
        setMonth(m);
        setError('');
      })
      .catch((e) => live && setError(errText(e, 'Could not load credit accounts.')));
    return () => {
      live = false;
    };
  }, [token, version]);

  const shown = useMemo(() => {
    if (!parties) return [];
    const needle = q.trim().toLowerCase();
    return parties
      .filter((p) => !needle || [p.name, p.phone].some((v) => String(v ?? '').toLowerCase().includes(needle)))
      .filter((p) => {
        if (filter === 'overdue') return Number(p.overdue) > 0;
        if (filter === 'owing') return Number(p.outstanding) > 0;
        if (filter === 'settled') return !(Number(p.outstanding) > 0);
        return true;
      })
      .sort((a, b) => (b.outstanding ?? 0) - (a.outstanding ?? 0));
  }, [parties, q, filter]);

  if (!parties) return error ? <p className="field__error">{error}</p> : <PageLoader label="Loading credit accounts" />;

  if (openId) {
    return (
      <PartyDetail
        id={openId}
        token={token}
        backLabel={backTo ? 'Back to booking' : 'All credit accounts'}
        onBack={() => {
          if (backTo) {
            navigate(backTo);
            return;
          }
          setOpenId(null);
          if (searchParams.has('party')) {
            setSearchParams((prev) => {
              const next = new URLSearchParams(prev);
              next.delete('party');
              return next;
            }, { replace: true });
          }
          setVersion((v) => v + 1);
        }}
      />
    );
  }

  const header = (
    <header className="cp-head">
      <div className="cp-head__text">
        <h2>Credit accounts</h2>
        <p>Bills left to pay later: who owes what, and the payments received.</p>
      </div>
      <div className="cp-tabs" role="tablist" aria-label="Credit views">
        {[
          ['accounts', 'Accounts'],
          ['register', 'Register'],
        ].map(([k, label]) => (
          <button key={k} type="button" role="tab" aria-selected={view === k} className={view === k ? 'is-active' : ''} onClick={() => setView(k)}>
            {label}
          </button>
        ))}
      </div>
    </header>
  );

  if (view === 'register') {
    return (
      <div className="cp">
        {header}
        <RegisterView token={token} />
      </div>
    );
  }

  const totals = aging?.totals ?? {};
  const total = Number(totals.total ?? 0);
  const overdueTotal = parties.reduce((n, p) => n + Number(p.overdue || 0), 0);
  const owing = parties.filter((p) => Number(p.outstanding) > 0);
  const counts = {
    all: parties.length,
    overdue: parties.filter((p) => Number(p.overdue) > 0).length,
    owing: owing.length,
    settled: parties.length - owing.length,
  };
  const FILTERS = [
    ['all', 'All'],
    ['overdue', 'Overdue'],
    ['owing', 'Owing'],
    ['settled', 'Settled'],
  ];

  return (
    <div className="cp">
      {header}

      <section className="cp-card cp-summary" aria-label="Credit summary">
        <div className="cp-summary__top">
          <div className="cp-summary__main">
            <span className="cp-eyebrow">Total outstanding</span>
            <strong className="cp-summary__total">{formatPrice(total)}</strong>
            <span className="cp-summary__sub">
              {owing.length === 0 ? 'Nothing owed right now' : `from ${owing.length} ${owing.length === 1 ? 'customer' : 'customers'}`}
            </span>
          </div>
          <dl className="cp-stats">
            <div className={`cp-stat${overdueTotal > 0 ? ' cp-stat--bad' : ''}`}>
              <dt>Overdue</dt>
              <dd>{formatPrice(overdueTotal)}</dd>
            </div>
            <div className="cp-stat">
              <dt>Given this month</dt>
              <dd>{formatPrice(month?.creditGiven ?? 0)}</dd>
            </div>
            <div className={`cp-stat${Number(month?.recovered) > 0 ? ' cp-stat--good' : ''}`}>
              <dt>Recovered this month</dt>
              <dd>{formatPrice(month?.recovered ?? 0)}</dd>
            </div>
          </dl>
        </div>

        <div className="cp-age" role="img" aria-label={`Ageing of ${formatPrice(total)} outstanding`}>
          {total > 0 ? (
            BUCKETS.filter(([k]) => Number(totals[k]) > 0).map(([k, label]) => (
              <span key={k} className={`cp-age__seg cp-age__seg--${k}`} style={{ flexGrow: Number(totals[k]) }} title={`${label}: ${formatPrice(totals[k])}`} />
            ))
          ) : (
            <span className="cp-age__empty" />
          )}
        </div>
        <ul className="cp-legend">
          {BUCKETS.map(([k, label]) => (
            <li key={k}>
              <i className={`cp-dot cp-age__seg--${k}`} aria-hidden="true" />
              <span>{label}</span>
              <b>{formatPrice(totals[k] ?? 0)}</b>
            </li>
          ))}
        </ul>
      </section>

      <section className="cp-card cp-ledger" aria-label="Customers">
        <div className="cp-toolbar">
          <label className="cp-search">
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
              <circle cx="11" cy="11" r="7" />
              <path d="m20 20-3.5-3.5" />
            </svg>
            <input type="search" placeholder="Search name or phone" aria-label="Search customers by name or phone" value={q} onChange={(e) => setQ(e.target.value)} />
          </label>
          <div className="cp-chips" role="group" aria-label="Filter customers">
            {FILTERS.map(([k, label]) => (
              <button key={k} type="button" className="cp-chip" aria-pressed={filter === k} onClick={() => setFilter(k)}>
                {label}
                <span>{counts[k]}</span>
              </button>
            ))}
          </div>
        </div>
        {error && <p className="field__error cp-error">{error}</p>}

        {parties.length === 0 ? (
          <div className="cp-empty">
            <span className="cp-empty__icon" aria-hidden="true">
              <svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
                <rect x="3" y="6" width="18" height="13" rx="2" />
                <path d="M3 10h18M7 15h3" />
              </svg>
            </span>
            <strong>No credit accounts yet</strong>
            <p>Choose “Put on credit” while billing a room, table, bar order or event, and the customer appears here.</p>
          </div>
        ) : shown.length === 0 ? (
          <div className="cp-empty">
            <strong>No customer matches</strong>
            <p>Try another name or number, or change the filter.</p>
          </div>
        ) : (
          <div className="cp-table" role="table" aria-label="Credit customers">
            <div className="cp-row cp-row--head" role="row">
              <span role="columnheader">Customer</span>
              <span role="columnheader">Status</span>
              <span role="columnheader" className="cp-num">Outstanding</span>
              <span aria-hidden="true" />
            </div>
            {shown.map((p) => {
              const owes = Number(p.outstanding) > 0;
              const late = Number(p.overdue) > 0;
              return (
                <div
                  key={p.id}
                  className="cp-row cp-row--item"
                  role="row"
                  tabIndex={0}
                  onClick={() => setOpenId(p.id)}
                  onKeyDown={(e) => (e.key === 'Enter' || e.key === ' ') && (e.preventDefault(), setOpenId(p.id))}
                >
                  <span className="cp-who" role="cell">
                    <i className="cp-avatar" aria-hidden="true">{initialsOf(p.name)}</i>
                    <span>
                      <strong>{p.name}</strong>
                      <small>
                        {p.phone || 'No phone'}
                        {!p.isActive && ' · switched off'}
                      </small>
                    </span>
                  </span>
                  <span role="cell">
                    {late ? (
                      <span className="cp-pill cp-pill--bad">{formatPrice(p.overdue)} overdue</span>
                    ) : owes ? (
                      <span className="cp-pill cp-pill--warn">Not due yet</span>
                    ) : (
                      <span className="cp-pill cp-pill--good">Settled</span>
                    )}
                  </span>
                  <span className={`cp-num cp-amount${owes ? '' : ' cp-amount--zero'}`} role="cell">
                    {formatPrice(p.outstanding ?? 0)}
                  </span>
                  <svg className="cp-chev" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                    <path d="m9 6 6 6-6 6" />
                  </svg>
                </div>
              );
            })}
            <div className="cp-foot">
              Showing {shown.length} of {parties.length} {parties.length === 1 ? 'customer' : 'customers'}
            </div>
          </div>
        )}
      </section>
    </div>
  );
}

const AGE_LABEL = { current: 'Not due', d1_30: '1–30 days', d31_60: '31–60 days', d61_90: '61–90 days', d90plus: '90+ days' };
const isoDay = (d) => d.toISOString().slice(0, 10);

// Credit register: every bill put on credit in a period, what has been paid against it and what is still
// open (with its age), plus the payments received in the period. Credit given is billed, not cash; the
// payments received are cash of the period — the same split the sales reports use.
function RegisterView({ token }) {
  const now = new Date();
  const monthStart = isoDay(new Date(now.getFullYear(), now.getMonth(), 1));
  const [from, setFrom] = useState(monthStart);
  const [to, setTo] = useState(isoDay(now));
  const [source, setSource] = useState('');
  const [data, setData] = useState(null);
  const [error, setError] = useState('');

  useEffect(() => {
    let live = true;
    apiGet(`/credit/reports/register?from=${from}&to=${to}${source ? `&source=${source}` : ''}`, { token })
      .then((d) => {
        if (!live) return;
        setData(d);
        setError('');
      })
      .catch((e) => live && setError(errText(e, 'Could not load the credit register.')));
    return () => {
      live = false;
    };
  }, [token, from, to, source]);

  // Quick periods, so the usual question ("this month? last month?") is one tap.
  const PRESETS = [
    ['This month', () => [monthStart, isoDay(now)]],
    ['Last month', () => [isoDay(new Date(now.getFullYear(), now.getMonth() - 1, 1)), isoDay(new Date(now.getFullYear(), now.getMonth(), 0))]],
    ['Last 90 days', () => [isoDay(new Date(now.getTime() - 89 * 86400000)), isoDay(now)]],
  ];
  const presetActive = (fn) => {
    const [f, t2] = fn();
    return f === from && t2 === to;
  };

  const sm = data?.summary;
  const methods = sm ? Object.entries(sm.receivedByMethod) : [];
  const AGE_TONE = { current: 'warn', d1_30: 'bad', d31_60: 'bad', d61_90: 'bad', d90plus: 'bad' };

  return (
    <>
      <section className="cp-card cr-filters" aria-label="Filters">
        <div className="cr-dates">
          <label className="cd-field">
            <span>From</span>
            <input className="cd-input" type="date" value={from} max={to} onChange={(e) => setFrom(e.target.value)} />
          </label>
          <label className="cd-field">
            <span>To</span>
            <input className="cd-input" type="date" value={to} min={from} onChange={(e) => setTo(e.target.value)} />
          </label>
          <div className="cp-chips" role="group" aria-label="Quick periods">
            {PRESETS.map(([label, fn]) => (
              <button
                key={label}
                type="button"
                className="cp-chip"
                aria-pressed={presetActive(fn)}
                onClick={() => {
                  const [f, t2] = fn();
                  setFrom(f);
                  setTo(t2);
                }}
              >
                {label}
              </button>
            ))}
          </div>
        </div>
        <div className="cp-chips" role="group" aria-label="Bills from">
          {[['', 'All bills'], ...Object.entries(SOURCE)].map(([k, label]) => (
            <button key={k || 'all'} type="button" className="cp-chip" aria-pressed={source === k} onClick={() => setSource(k)}>
              {label}
            </button>
          ))}
        </div>
      </section>

      {error && <p className="field__error">{error}</p>}
      {!data ? (
        <PageLoader label="Loading credit register" />
      ) : (
        <>
          <section className="cr-kpis" aria-label="Summary">
            <div className="cp-card cr-kpi">
              <span className="cp-eyebrow">Billed on credit</span>
              <strong>{formatPrice(sm.creditGiven)}</strong>
              <small>Sales, not cash</small>
            </div>
            <div className="cp-card cr-kpi">
              <span className="cp-eyebrow">Paid so far on these</span>
              <strong>{formatPrice(sm.paidSoFar)}</strong>
              <small>{sm.creditGiven > 0 ? `${Math.round((sm.paidSoFar / sm.creditGiven) * 100)}% of billed` : 'Nothing billed'}</small>
            </div>
            <div className={`cp-card cr-kpi${sm.outstanding > 0 ? ' cr-kpi--warn' : ''}`}>
              <span className="cp-eyebrow">Still outstanding</span>
              <strong>{formatPrice(sm.outstanding)}</strong>
              <small>{sm.outstanding > 0 ? 'Yet to be collected' : 'All collected'}</small>
            </div>
            <div className="cp-card cr-kpi cr-kpi--good">
              <span className="cp-eyebrow">Received in period</span>
              <strong>{formatPrice(sm.receivedInPeriod)}</strong>
              <small>
                {methods.length > 0
                  ? methods.map(([m, v]) => `${METHODS.find(([k]) => k === m)?.[1] ?? m} ${formatPrice(v)}`).join(' · ')
                  : 'Cash, incl. older bills'}
              </small>
            </div>
          </section>

          <p className="cr-note">
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
              <circle cx="12" cy="12" r="9" />
              <path d="M12 11v5M12 8h.01" />
            </svg>
            Billed on credit is sales, not cash. Received in period is cash, and includes payments for bills written earlier.
          </p>

          <section className="cp-card" aria-label="By customer">
            <div className="cd-card-head">
              <h3>By customer</h3>
              <span>{data.byParty.length} {data.byParty.length === 1 ? 'customer' : 'customers'}</span>
            </div>
            {data.byParty.length === 0 ? (
              <div className="cp-empty">
                <strong>No bills on credit in this period</strong>
                <p>Try a wider period, or choose All bills.</p>
              </div>
            ) : (
              <div role="table" aria-label="Credit by customer">
                <div className="cr-party cd-bill--head" role="row">
                  <span role="columnheader">Customer</span>
                  <span role="columnheader" className="cp-num">Billed on credit</span>
                  <span role="columnheader" className="cp-num">Paid</span>
                  <span role="columnheader" className="cp-num">Outstanding</span>
                </div>
                {data.byParty.map((p) => (
                  <div className="cr-party cr-row" role="row" key={p.partyId}>
                    <span className="cp-who" role="cell">
                      <i className="cp-avatar" aria-hidden="true">{initialsOf(p.party)}</i>
                      <span>
                        <strong>{p.party}</strong>
                      </span>
                    </span>
                    <span className="cp-num" role="cell">{formatPrice(p.given)}</span>
                    <span className="cp-num" role="cell">
                      {formatPrice(p.paid)}
                      <i className="cd-meter cr-meter" aria-hidden="true"><b style={{ width: `${p.given > 0 ? Math.min(100, Math.round((p.paid / p.given) * 100)) : 0}%` }} /></i>
                    </span>
                    <span className={`cp-num cp-amount${p.outstanding > 0 ? '' : ' cp-amount--zero'}`} role="cell">{formatPrice(p.outstanding)}</span>
                  </div>
                ))}
              </div>
            )}
          </section>

          <section className="cp-card" aria-label="Bills on credit">
            <div className="cd-card-head">
              <h3>Bills on credit</h3>
              <span>{data.entries.length} {data.entries.length === 1 ? 'bill' : 'bills'}</span>
            </div>
            {data.entries.length === 0 ? (
              <div className="cp-empty">
                <strong>No bills on credit</strong>
                <p>Nothing was put on credit in this period.</p>
              </div>
            ) : (
              <div className="cr-scroll">
                <div role="table" aria-label="Bills on credit" className="cr-table">
                  <div className="cr-bill cd-bill--head" role="row">
                    <span role="columnheader">Bill</span>
                    <span role="columnheader">Customer</span>
                    <span role="columnheader">Due</span>
                    <span role="columnheader" className="cp-num">Credit</span>
                    <span role="columnheader" className="cp-num">Paid</span>
                    <span role="columnheader" className="cp-num">Outstanding</span>
                    <span role="columnheader">Status</span>
                  </div>
                  {data.entries.map((e) => (
                    <div className="cr-bill cr-row" role="row" key={e.id}>
                      <span className="cd-bill__id" role="cell">
                        <strong>Bill {e.billNumber}</strong>
                        <small>{SOURCE[e.sourceType] ?? e.sourceType} · {fmtDate(e.billDate)}</small>
                      </span>
                      <span role="cell" className="cr-cust">{e.party}</span>
                      <span role="cell" className={e.age && e.age !== 'current' ? 'cd-due cd-due--late' : 'cd-due'}>{fmtDate(e.dueDate)}</span>
                      <span className="cp-num" role="cell">{formatPrice(e.amount)}</span>
                      <span className="cp-num" role="cell">{formatPrice(e.paidAmount)}</span>
                      <span className={`cp-num cp-amount${e.outstanding > 0 ? '' : ' cp-amount--zero'}`} role="cell">{formatPrice(e.outstanding)}</span>
                      <span role="cell">
                        {e.age ? (
                          <span className={`cp-pill cp-pill--${AGE_TONE[e.age] ?? 'warn'}`}>{e.age === 'current' ? 'Not due' : `${AGE_LABEL[e.age]} late`}</span>
                        ) : (
                          <span className="cp-pill cp-pill--good">Settled</span>
                        )}
                      </span>
                    </div>
                  ))}
                </div>
              </div>
            )}
          </section>

          <section className="cp-card" aria-label="Payments received">
            <div className="cd-card-head">
              <h3>Payments received</h3>
              <span>{data.receipts.length} in this period</span>
            </div>
            {data.receipts.length === 0 ? (
              <div className="cp-empty">
                <strong>No payments in this period</strong>
                <p>Payments received against credit show here.</p>
              </div>
            ) : (
              <ul className="cd-pays cr-pays">
                {data.receipts.map((r) => (
                  <li key={r.id}>
                    <span className="cd-pay__id">
                      <strong>{r.receiptNumber} · {r.party}</strong>
                      <small>
                        {fmtDate(r.receivedAt)}
                        {r.reference ? ` · Ref ${r.reference}` : ''}
                      </small>
                    </span>
                    <span className="cp-pill cd-method">{METHODS.find(([v]) => v === r.method)?.[1] ?? r.method}</span>
                    <span className="cd-pay__amt">{formatPrice(r.amount)}</span>
                  </li>
                ))}
              </ul>
            )}
          </section>
        </>
      )}
    </>
  );
}

function PartyDetail({ id, token, onBack, backLabel = 'All credit accounts' }) {
  const [party, setParty] = useState(null);
  const [error, setError] = useState('');
  const [form, setForm] = useState({ amount: '', method: 'CASH', reference: '', notes: '' });
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    let live = true;
    apiGet(`/credit/parties/${id}`, { token })
      .then((d) => live && setParty(d.party))
      .catch((e) => live && setError(errText(e, 'Could not load this account.')));
    return () => {
      live = false;
    };
  }, [id, token]);

  if (!party) return error ? <p className="field__error">{error}</p> : <PageLoader label="Loading account" />;

  const open = party.entries.filter((e) => e.status === 'OPEN' || e.status === 'PARTIAL');

  const receive = async (e) => {
    e.preventDefault();
    setError('');
    const amount = Number(form.amount);
    if (!(amount > 0)) return setError('Enter the amount received.');
    if (amount > party.outstanding + 0.005) return setError(`That is more than the ${formatPrice(party.outstanding)} owed.`);
    setBusy(true);
    try {
      // Oldest bills are settled first; the server splits the amount across them.
      const data = await apiPost(
        `/credit/parties/${id}/receipts`,
        { amount, method: form.method, ...(form.reference.trim() ? { reference: form.reference.trim() } : {}), ...(form.notes.trim() ? { notes: form.notes.trim() } : {}) },
        { token }
      );
      setParty(data.party);
      setForm({ amount: '', method: 'CASH', reference: '', notes: '' });
    } catch (err) {
      setError(errText(err, 'Could not record the payment.'));
    } finally {
      setBusy(false);
    }
  };

  const voidReceipt = async (r) => {
    const reason = window.prompt(`Void receipt ${r.receiptNumber}? Enter a reason:`);
    if (!reason?.trim()) return;
    try {
      setParty((await apiPost(`/credit/receipts/${r.id}/void`, { reason: reason.trim() }, { token })).party);
    } catch (err) {
      setError(errText(err, 'Could not void this receipt.'));
    }
  };

  const settledAll = !(Number(party.outstanding) > 0);
  const paidTotal = party.entries.reduce((n, e) => n + Number(e.paidAmount || 0), 0);
  const billedTotal = party.entries.reduce((n, e) => n + Number(e.amount || 0), 0);
  const lastPayment = party.receipts.find((r) => r.status !== 'VOID');
  const isLate = (e) => e.balance > 0 && e.dueDate && new Date(e.dueDate) < new Date();
  const ENTRY_STATUS = { OPEN: ['Open', 'warn'], PARTIAL: ['Part paid', 'warn'], SETTLED: ['Settled', 'good'] };

  return (
    <div className="cp cd">
      <button type="button" className="cd-back" onClick={onBack}>
        <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
          <path d="m15 6-6 6 6 6" />
        </svg>
        {backLabel}
      </button>

      <section className="cp-card cd-profile" aria-label="Customer">
        <div className="cd-profile__who">
          <i className="cp-avatar cd-avatar" aria-hidden="true">{initialsOf(party.name)}</i>
          <div>
            <h2>{party.name}</h2>
            <p>
              {party.phone || 'No phone'}
              {party.defaultCreditDays > 0 && ` · pays in ${party.defaultCreditDays} days`}
              {!party.isActive && ' · switched off'}
            </p>
          </div>
        </div>
        <div className="cd-profile__owes">
          <span className="cp-eyebrow">Outstanding</span>
          <strong className={settledAll ? 'is-settled' : ''}>{formatPrice(party.outstanding ?? 0)}</strong>
          {party.overdue > 0 ? <span className="cp-pill cp-pill--bad">{formatPrice(party.overdue)} overdue</span> : settledAll ? <span className="cp-pill cp-pill--good">All settled</span> : <span className="cp-pill cp-pill--warn">Not due yet</span>}
        </div>
        <dl className="cd-facts">
          <div>
            <dt>Bills on credit</dt>
            <dd>{party.entries.length}</dd>
          </div>
          <div>
            <dt>Billed on credit</dt>
            <dd>{formatPrice(billedTotal)}</dd>
          </div>
          <div>
            <dt>Paid so far</dt>
            <dd>{formatPrice(paidTotal)}</dd>
          </div>
          <div>
            <dt>Last payment</dt>
            <dd>{lastPayment ? fmtDate(lastPayment.receivedAt) : '—'}</dd>
          </div>
        </dl>
      </section>

      {error && <p className="field__error">{error}</p>}

      <div className="cd-grid">
        <div className="cd-main">
          <section className="cp-card" aria-label="Bills on credit">
            <div className="cd-card-head">
              <h3>Bills on credit</h3>
              <span>{party.entries.length} {party.entries.length === 1 ? 'bill' : 'bills'}</span>
            </div>
            {party.entries.length === 0 ? (
              <div className="cp-empty">
                <strong>No bills on credit</strong>
                <p>Bills put on credit for this customer appear here.</p>
              </div>
            ) : (
              <div className="cd-list" role="table" aria-label="Bills on credit">
                <div className="cd-bill cd-bill--head" role="row">
                  <span role="columnheader">Bill</span>
                  <span role="columnheader">Due</span>
                  <span role="columnheader" className="cp-num">Credit</span>
                  <span role="columnheader" className="cp-num">Paid</span>
                  <span role="columnheader" className="cp-num">Balance</span>
                </div>
                {party.entries.map((e) => {
                  const [label, tone] = ENTRY_STATUS[e.status] ?? [e.status, 'warn'];
                  const pct = e.amount > 0 ? Math.min(100, Math.round((e.paidAmount / e.amount) * 100)) : 0;
                  return (
                    <div className="cd-bill" role="row" key={e.id}>
                      <span className="cd-bill__id" role="cell">
                        <strong>Bill {e.billNumber}</strong>
                        <small>
                          {SOURCE[e.sourceType] ?? e.sourceType} · {fmtDate(e.createdAt)}
                        </small>
                      </span>
                      <span role="cell" className={isLate(e) ? 'cd-due cd-due--late' : 'cd-due'}>
                        {fmtDate(e.dueDate)}
                        {isLate(e) && <small>Overdue</small>}
                      </span>
                      <span className="cp-num" role="cell">{formatPrice(e.amount)}</span>
                      <span className="cp-num" role="cell">
                        {formatPrice(e.paidAmount)}
                        <i className="cd-meter" aria-hidden="true"><b style={{ width: `${pct}%` }} /></i>
                      </span>
                      <span className="cp-num cd-balance" role="cell">
                        {formatPrice(e.balance)}
                        <span className={`cp-pill cp-pill--${tone}`}>{label}</span>
                      </span>
                    </div>
                  );
                })}
                {open.length > 0 && (
                  <div className="cp-foot cd-total">
                    <span>Total outstanding</span>
                    <strong>{formatPrice(party.outstanding)}</strong>
                  </div>
                )}
              </div>
            )}
          </section>

          <section className="cp-card" aria-label="Payments received">
            <div className="cd-card-head">
              <h3>Payments received</h3>
              <span>{party.receipts.filter((r) => r.status !== 'VOID').length} recorded</span>
            </div>
            {party.receipts.length === 0 ? (
              <div className="cp-empty">
                <strong>Nothing received yet</strong>
                <p>Payments you record for this customer are listed here.</p>
              </div>
            ) : (
              <ul className="cd-pays">
                {party.receipts.map((r) => (
                  <li key={r.id} className={r.status === 'VOID' ? 'is-void' : ''}>
                    <span className="cd-pay__id">
                      <strong>{r.receiptNumber}</strong>
                      <small>
                        {fmtDate(r.receivedAt)}
                        {r.reference ? ` · Ref ${r.reference}` : ''}
                      </small>
                    </span>
                    <span className="cp-pill cd-method">{METHODS.find(([v]) => v === r.method)?.[1] ?? r.method}</span>
                    <span className="cd-pay__amt">{formatPrice(r.amount)}</span>
                    {r.status === 'VOID' ? (
                      <span className="cp-pill cp-pill--bad" title={r.voidReason}>Void</span>
                    ) : (
                      <button type="button" className="cd-void" onClick={() => voidReceipt(r)}>
                        Void
                      </button>
                    )}
                  </li>
                ))}
              </ul>
            )}
          </section>
        </div>

        <aside className="cd-side">
          {settledAll ? (
            <section className="cp-card cd-settled">
              <span className="cp-empty__icon" aria-hidden="true">
                <svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
                  <path d="m5 12 5 5 9-10" />
                </svg>
              </span>
              <strong>Nothing to collect</strong>
              <p>{party.name} has paid every bill on credit.</p>
            </section>
          ) : (
            <form className="cp-card cd-receive" onSubmit={receive}>
              <h3>Receive payment</h3>

              <label className="cd-field">
                <span>Amount</span>
                <div className="cd-money">
                  <i aria-hidden="true">₹</i>
                  <input type="number" min="0" step="1" inputMode="decimal" placeholder="0" value={form.amount} onChange={(e) => setForm({ ...form, amount: e.target.value })} />
                </div>
              </label>
              <button type="button" className="cd-full" onClick={() => setForm({ ...form, amount: String(party.outstanding) })}>
                Receive full {formatPrice(party.outstanding)}
              </button>

              <div className="cd-field" role="group" aria-label="Payment method">
                <span>Method</span>
                <div className="cd-methods">
                  {METHODS.map(([v, l]) => (
                    <button key={v} type="button" aria-pressed={form.method === v} onClick={() => setForm({ ...form, method: v })}>
                      {l}
                    </button>
                  ))}
                </div>
              </div>

              {form.method !== 'CASH' && (
                <label className="cd-field">
                  <span>{form.method === 'CHEQUE' ? 'Cheque number' : 'Transaction number'} <em>(optional)</em></span>
                  <input className="cd-input" maxLength={64} value={form.reference} onChange={(e) => setForm({ ...form, reference: e.target.value })} />
                </label>
              )}

              <label className="cd-field">
                <span>Note <em>(optional)</em></span>
                <input className="cd-input" maxLength={300} value={form.notes} onChange={(e) => setForm({ ...form, notes: e.target.value })} />
              </label>

              <button type="submit" className="cd-submit" disabled={busy}>
                {busy ? 'Saving…' : Number(form.amount) > 0 ? `Record ${formatPrice(Number(form.amount))}` : 'Record payment'}
              </button>
              <p className="cd-hint">Applied to the oldest bills first.</p>
            </form>
          )}
        </aside>
      </div>
    </div>
  );
}
