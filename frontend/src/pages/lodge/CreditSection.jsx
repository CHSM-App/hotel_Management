import { useEffect, useRef, useState } from 'react';
import { apiGet } from '../../lib/api';
import { formatPrice } from './priceFormat';
import { creditAmountOf } from './creditShared';
import './forms.css';
import './CreditSection.css';

// "Put on credit": the part of a bill the guest will pay later. Sits under the payment rows on every
// billing screen. Off by default; when on, the desk says how much, and to whom — an existing credit
// account found by name or phone, or a new one typed in on the spot (a name and a phone).
//
// Controlled: `value` is the shape from creditShared.emptyCredit(). `due` is the whole amount the
// bill still asks for; `onChange` receives the next value. The parent turns it into the payment
// rows' target (due minus credit) and into the request body.
// prefillName / prefillPhone: the bill's own guest or customer. "+ New customer" opens with them filled in, and
// if a credit customer with that exact phone already exists the desk is told, with a one-tap way to use them.
export default function CreditSection({ value, onChange, due, token, idPrefix = 'credit', error, prefillName = '', prefillPhone = '' }) {
  const [query, setQuery] = useState('');
  const [results, setResults] = useState([]);
  const [searching, setSearching] = useState(false);
  const [match, setMatch] = useState(null); // {phone, party} — an existing customer with the typed phone
  const seq = useRef(0);

  const set = (patch) => onChange({ ...value, ...patch });
  const setNew = (patch) => set({ newParty: { ...value.newParty, ...patch } });

  // Type-ahead, debounced; the sequence number drops answers that arrive out of order.
  useEffect(() => {
    if (!value.on || value.partyMode !== 'pick' || value.party) return undefined;
    const mine = ++seq.current;
    const t = setTimeout(async () => {
      setSearching(true);
      try {
        const data = await apiGet(`/credit/parties?q=${encodeURIComponent(query.trim())}`, { token });
        if (mine === seq.current) setResults(data.parties ?? []);
      } catch {
        if (mine === seq.current) setResults([]);
      } finally {
        if (mine === seq.current) setSearching(false);
      }
    }, 250);
    return () => clearTimeout(t);
  }, [query, value.on, value.partyMode, value.party, token]);

  const digits = (s) => String(s ?? '').replace(/\D/g, '').slice(-10);

  // Opens the new-customer form already filled from the bill, never over something the desk typed.
  const startNew = () => {
    const np = value.newParty;
    set({
      partyMode: 'new',
      party: null,
      newParty: {
        ...np,
        name: np.name.trim() ? np.name : String(prefillName ?? '').trim(),
        phone: np.phone.trim() ? np.phone : digits(prefillPhone),
      },
    });
  };

  // Is there already a credit customer on this exact number? Looked up once ten digits are in.
  const phone10 = digits(value.newParty.phone);
  useEffect(() => {
    if (!value.on || value.partyMode !== 'new' || phone10.length !== 10) return undefined;
    let live = true;
    apiGet(`/credit/parties?q=${phone10}`, { token })
      .then((data) => {
        if (!live) return;
        const hit = (data.parties ?? []).find((r) => digits(r.phone) === phone10);
        setMatch({ phone: phone10, party: hit ?? null });
      })
      .catch(() => live && setMatch(null));
    return () => {
      live = false;
    };
  }, [phone10, value.on, value.partyMode, token]);
  const exact = value.partyMode === 'new' && match?.phone === phone10 ? match.party : null;

  const toggle = (on) =>
    onChange({ ...value, on, amount: on ? String(Math.max(0, due)) : '' });

  const credit = creditAmountOf(value, due);
  const p = value.newParty;
  const fid = (k) => `${idPrefix}${k}`;

  return (
    <div className="credit-section">
      <label className="credit-section__toggle">
        <input type="checkbox" checked={value.on} onChange={(e) => toggle(e.target.checked)} />
        <span>
          <strong>Put on credit</strong> — customer pays later
        </span>
      </label>

      {value.on && (
        <div className="credit-section__body">
          <div className="credit-section__row">
            <label htmlFor={fid('Amount')}>Credit amount</label>
            <input
              id={fid('Amount')}
              type="number"
              min="0"
              step="1"
              inputMode="numeric"
              value={value.amount}
              onFocus={(e) => e.target.select()}
              onChange={(e) => set({ amount: e.target.value })}
            />
            <button type="button" className="credit-section__link" onClick={() => set({ amount: String(Math.max(0, due)) })}>
              Full {formatPrice(Math.max(0, due))}
            </button>
          </div>
          <p className="credit-section__hint">
            {credit >= due && due > 0
              ? 'The whole bill goes on credit — nothing to collect now.'
              : `Collect ${formatPrice(Math.max(0, due - credit))} now, ${formatPrice(credit)} later.`}
          </p>

          <div className="credit-section__tabs" role="tablist">
            <button
              type="button"
              role="tab"
              aria-selected={value.partyMode === 'pick'}
              className={value.partyMode === 'pick' ? 'is-active' : ''}
              onClick={() => set({ partyMode: 'pick' })}
            >
              Existing customer
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={value.partyMode === 'new'}
              className={value.partyMode === 'new' ? 'is-active' : ''}
              onClick={startNew}
            >
              + New customer
            </button>
          </div>

          {value.partyMode === 'pick' ? (
            value.party ? (
              <div className="credit-section__chosen">
                <div>
                  <strong>{value.party.name}</strong>
                  <span>
                    {value.party.phone || ''}
                    {value.party.outstanding > 0 ? ` · owes ${formatPrice(value.party.outstanding)}` : ''}
                  </span>
                </div>
                <button type="button" className="credit-section__link" onClick={() => set({ party: null })}>
                  Change
                </button>
              </div>
            ) : (
              <>
                <input
                  id={fid('Search')}
                  className="credit-section__search"
                  placeholder="Search by name or phone"
                  value={query}
                  autoComplete="off"
                  onChange={(e) => setQuery(e.target.value)}
                />
                <ul className="credit-section__results">
                  {results.map((r) => (
                    <li key={r.id}>
                      <button type="button" onClick={() => set({ party: r })}>
                        <strong>{r.name}</strong>
                        <span>
                          {r.phone || ''}
                          {r.outstanding > 0 ? ` · owes ${formatPrice(r.outstanding)}` : ''}
                        </span>
                      </button>
                    </li>
                  ))}
                  {!searching && results.length === 0 && (
                    <li className="credit-section__empty">
                      No match. <button type="button" className="credit-section__link" onClick={startNew}>Add as new customer</button>
                    </li>
                  )}
                </ul>
              </>
            )
          ) : (
            <div className="credit-section__form">
              <input id={fid('Name')} placeholder="Customer name" value={p.name} maxLength={150} onChange={(e) => setNew({ name: e.target.value })} />
              <input id={fid('Phone')} placeholder="Phone (10 digits)" inputMode="numeric" value={p.phone} maxLength={14} onChange={(e) => setNew({ phone: e.target.value })} />
              {exact && (
                <div className="credit-section__alert" role="alert">
                  <div>
                    <strong>{exact.name}</strong> is already a credit customer with this number
                    {exact.outstanding > 0 ? ` and owes ${formatPrice(exact.outstanding)}` : ''}.
                  </div>
                  <button type="button" className="credit-section__link" onClick={() => set({ partyMode: 'pick', party: exact })}>
                    Use this customer
                  </button>
                </div>
              )}
              <div className="credit-section__two">
                <input
                  type="number"
                  min="0"
                  max="365"
                  placeholder="Credit days (e.g. 30)"
                  value={p.defaultCreditDays}
                  onChange={(e) => setNew({ defaultCreditDays: e.target.value })}
                />
              </div>
            </div>
          )}

          <div className="credit-section__row">
            <label htmlFor={fid('Due')}>Due date</label>
            <input id={fid('Due')} type="date" value={value.dueDate} onChange={(e) => set({ dueDate: e.target.value })} />
            <span className="credit-section__hint">Optional — otherwise from the customer’s credit days.</span>
          </div>
        </div>
      )}
      {error}
    </div>
  );
}
