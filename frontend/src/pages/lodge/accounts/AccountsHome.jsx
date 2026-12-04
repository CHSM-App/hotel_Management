import { useCallback, useEffect, useMemo, useState } from 'react';
import ActionModal from '../../../components/ActionModal';
import { KpiCheck, KpiClock, KpiFunnel, KpiPie, KpiRupee } from '../../../components/KpiGlyphs';
import { ApiError, apiGet, apiPost } from '../../../lib/api';
import { getSession } from '../../../lib/auth';
import { TONE, formatDay, formatRange, isoDate, ledgerPath, todayIso } from '../../../lib/accountsApi';
import { formatPrice } from '../priceFormat';
import { PAYMENT_METHOD_LABEL, PAYMENT_METHOD_OPTIONS } from '../paymentMethods';
import BooksLockBar from './BooksLockBar';
import { Chip, Panel, PanelGrid, StatRow, Stat } from './AccountsKit';

const num = (v) => Number(v) || 0;

// The first page of Accounts: today's or this month's numbers, where the money
// came in, what is still to collect and what is still to pay. Every figure
// comes from the same ledgers the other pages show, so they agree.
export default function AccountsHome({ permissions = [], onOpenSection }) {
  const token = getSession()?.token;
  const [today, setToday] = useState(false);
  const [ledgers, setLedgers] = useState({}); // { sales, money, expenses } — undefined while loading, null on failure
  const [dues, setDues] = useState(null);
  const [credit, setCredit] = useState(null); // { total, top } — stays null without the credit permissions
  const [loading, setLoading] = useState(true);
  const [reload, setReload] = useState(0);
  const [moneyModal, setMoneyModal] = useState(null); // { title, items, refund }

  const range = useMemo(() => {
    const now = new Date();
    return { from: today ? isoDate(now) : isoDate(new Date(now.getFullYear(), now.getMonth(), 1)), to: isoDate(now) };
  }, [today, reload]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    let ignore = false;
    const get = (path) => apiGet(path, { token }).catch(() => null);
    Promise.all([
      get(ledgerPath('sales', range)),
      get(ledgerPath('money', range)),
      get(ledgerPath('expenses', range)),
      get('/accounts/dues'),
      get('/credit/reports/outstanding'),
      get('/credit/parties'),
    ]).then(([sales, money, expenses, dueData, aging, parties]) => {
      if (ignore) return;
      setLedgers({ sales, money, expenses });
      setDues(dueData);
      setCredit(
        aging && parties
          ? {
              total: num(aging.totals?.total),
              top: (parties.parties || [])
                .filter((p) => num(p.outstanding) > 0)
                .sort((a, b) => num(b.outstanding) - num(a.outstanding))
                .slice(0, 3),
            }
          : null
      );
      setLoading(false);
    });
    return () => {
      ignore = true;
    };
  }, [token, range, reload]);

  const refresh = useCallback(() => setReload((n) => n + 1), []);
  const { sales, money, expenses } = ledgers;
  const failed = !loading && !sales && !money && !expenses;
  const soldAmount = num(sales?.totals?.all?.amount);
  const spent = num(expenses?.totals?.all?.amount);

  // Money in, split by how it was paid (cancelled entries do not count).
  const byMode = useMemo(() => {
    const totals = {};
    for (const day of money?.days || []) {
      for (const e of day.entries) {
        if (e.status === 'CANCELLED' || e.direction !== 'IN') continue;
        const key = e.mode || 'UNRECORDED';
        totals[key] = (totals[key] || 0) + num(e.amount);
      }
    }
    return Object.entries(totals).sort((a, b) => b[1] - a[1]);
  }, [money]);

  const panels = [];
  if (money) {
    panels.push(
      <Panel
        key="modes"
        title="Money in by mode"
        empty="No money received in this period."
        rows={byMode.map(([mode, amount]) => ({ label: PAYMENT_METHOD_LABEL[mode] || 'Not recorded', amount: formatPrice(amount) }))}
      />
    );
  }
  if (dues) {
    const p = dues.payables;
    panels.push(
      <Panel
        key="pay"
        tone={TONE.wait}
        title={`Still to pay (all dates) · ${formatPrice(num(p?.total))}`}
        empty="Nothing is waiting to be paid."
        onClick={() => onOpenSection?.('acc-expenses')}
        rows={(p?.items || []).slice(0, 3).map((e) => ({
          label: [e.party, e.description].filter(Boolean).join(' · '),
          amount: formatPrice(e.due),
        }))}
      />
    );
  }
  if (credit || dues) {
    const manual = num(dues?.manualReceivables?.total);
    const income = num(dues?.incomeReceivables?.total);
    const bills = num(dues?.billShortfalls?.total);
    const rows = [
      ...(credit?.top || []).map((p) => ({ label: p.name, amount: formatPrice(p.outstanding) })),
      ...(manual > 0 ? [{ label: 'Manual credit sales (open each in Sales)', amount: formatPrice(manual) }] : []),
      ...(income > 0 ? [{ label: 'Other income not received', amount: formatPrice(income) }] : []),
      ...(bills > 0 ? [{ label: 'On bills already raised', amount: formatPrice(bills) }] : []),
    ];
    panels.push(
      <Panel
        key="collect"
        tone={TONE.out}
        title={`To collect (all dates) · ${formatPrice(num(credit?.total) + manual + income + bills)}`}
        empty="No one owes you money."
        onClick={credit ? () => onOpenSection?.('credit') : undefined}
        rows={rows}
      />
    );
  }
  for (const [key, title, group, refund] of [
    ['refund', 'To refund guests', dues?.refundsDue, true],
    ['short', 'Still to collect on bills', dues?.billShortfalls, false],
  ]) {
    if (!group?.items?.length) continue;
    panels.push(
      <Panel
        key={key}
        tone={refund ? TONE.out : TONE.wait}
        title={`${title} · ${formatPrice(num(group.total))}`}
        onClick={() => setMoneyModal({ title, items: group.items, refund })}
        rows={group.items.slice(0, 3).map((i) => ({
          label: [i.description, i.party].filter(Boolean).join(' · '),
          amount: formatPrice(i.due),
        }))}
      />
    );
  }

  return (
    <div>
      <div className="acc-heading">
        <div>
          <h2 className="acc-heading__title">{today ? 'Today' : 'This month'}</h2>
          <p className="acc-heading__sub">{formatRange(range.from, range.to)}</p>
        </div>
        <div className="acc-chips" role="group" aria-label="Period" style={{ margin: 0 }}>
          <Chip on={today} onClick={() => setToday(true)}>Today</Chip>
          <Chip on={!today} onClick={() => setToday(false)}>This month</Chip>
        </div>
      </div>

      <BooksLockBar canSet={permissions.includes('profitLoss.view')} />

      {failed ? (
        <div className="dash-card">
          <div className="dash-state">
            <p>Could not load the numbers.</p>
            <button type="button" className="btn-secondary" onClick={refresh}>
              Try again
            </button>
          </div>
        </div>
      ) : loading && !sales && !money && !expenses ? (
        <div className="dash-card">
          <div className="dash-state">Loading…</div>
        </div>
      ) : (
        <>
          <StatRow>
            <Stat label="Sales" value={formatPrice(soldAmount)} glyph={KpiRupee} onClick={() => onOpenSection?.('acc-sales')} />
            <Stat label="Money in" value={formatPrice(num(money?.totals?.all?.in))} glyph={KpiCheck} tone={TONE.in} onClick={() => onOpenSection?.('acc-money')} />
            <Stat label="Money out" value={formatPrice(num(money?.totals?.all?.out))} glyph={KpiClock} tone={TONE.out} onClick={() => onOpenSection?.('acc-money')} />
            <Stat label="Expenses" value={formatPrice(spent)} glyph={KpiPie} tone={TONE.wait} onClick={() => onOpenSection?.('acc-expenses')} />
            {/* Billed minus spent: a quick read, not an accounting profit. The
                label says so, because sales carry tax and expenses may be unpaid. */}
            <Stat label="Billed − expenses" sub="With tax · not profit" value={formatPrice(soldAmount - spent)} glyph={KpiFunnel} />
          </StatRow>
          <PanelGrid>{panels}</PanelGrid>
        </>
      )}

      {moneyModal && (
        <BillMoneyModal key={moneyModal.title} state={moneyModal} token={token} onClose={() => setMoneyModal(null)} onSaved={() => { setMoneyModal(null); refresh(); }} />
      )}
    </div>
  );
}

// "To refund guests" / "Still to collect on bills": pick a bill, then record the
// money that moved (POST /accounts/guest-payments).
function BillMoneyModal({ state, token, onClose, onSaved }) {
  const [item, setItem] = useState(null);
  const [form, setForm] = useState({ amount: '', date: todayIso(), method: 'CASH', reference: '' });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  const choose = (it) => {
    setItem(it);
    setForm({ amount: String(it.due), date: todayIso(), method: 'CASH', reference: '' });
    setError('');
  };
  const verb = state.refund ? 'Refund paid' : 'Money collected';

  const save = async () => {
    const amount = Number(form.amount);
    if (!(amount > 0)) return setError('Enter an amount above zero.');
    setBusy(true);
    setError('');
    try {
      await apiPost(
        '/accounts/guest-payments',
        { kind: item.kind, billId: item.id, amount, paymentMethod: form.method, referenceNumber: form.reference.trim(), date: form.date },
        { token }
      );
      onSaved();
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not record that.');
    } finally {
      setBusy(false);
    }
  };

  if (!item) {
    return (
      <ActionModal open tone="brand" title={state.title} confirmLabel="Close" cancelLabel={null} onConfirm={onClose} onCancel={onClose}>
        <ul className="acc-people">
          {state.items.map((it) => (
            <li key={`${it.kind}-${it.id}`}>
              <button type="button" className="acc-person" style={{ width: '100%', cursor: 'pointer', font: 'inherit' }} onClick={() => choose(it)}>
                <span className="acc-person__body" style={{ textAlign: 'left' }}>
                  <span className="acc-person__name">{[it.description, it.party].filter(Boolean).join(' · ')}</span>
                  <span className="acc-person__sub" style={{ display: 'block' }}>{formatDay(it.date)}</span>
                </span>
                <span className="acc-person__end">{formatPrice(it.due)}</span>
              </button>
            </li>
          ))}
        </ul>
      </ActionModal>
    );
  }

  return (
    <ActionModal
      open
      tone="brand"
      title={`${verb} · ${item.description}`}
      confirmLabel="Record"
      busyLabel="Saving…"
      busy={busy}
      error={error}
      onConfirm={save}
      onCancel={() => setItem(null)}
      cancelLabel="Back"
    >
      <div className="acc-form">
        <div className="field">
          <label htmlFor="gp-amount">Amount</label>
          <input id="gp-amount" type="number" min="0" step="0.01" value={form.amount} onChange={(e) => setForm({ ...form, amount: e.target.value })} />
        </div>
        <div className="acc-form__row">
          <div className="field">
            <label htmlFor="gp-date">Date the money moved</label>
            <input id="gp-date" type="date" min={String(item.date).slice(0, 10)} max={todayIso()} value={form.date} onChange={(e) => setForm({ ...form, date: e.target.value })} />
          </div>
          <div className="field">
            <label htmlFor="gp-method">Paid by</label>
            <select id="gp-method" value={form.method} onChange={(e) => setForm({ ...form, method: e.target.value })}>
              {PAYMENT_METHOD_OPTIONS.map(([key, label]) => (
                <option key={key} value={key}>{label}</option>
              ))}
            </select>
          </div>
        </div>
        <div className="field">
          <label htmlFor="gp-ref">Reference number (optional)</label>
          <input id="gp-ref" value={form.reference} onChange={(e) => setForm({ ...form, reference: e.target.value })} />
        </div>
      </div>
    </ActionModal>
  );
}
