import { Suspense, lazy, useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import ActionModal from '../../../components/ActionModal';
import FilterPopover from '../../../components/FilterPopover';
import MotionButton from '../../../components/MotionButton';
import { KpiCheck, KpiClock, KpiFunnel, KpiPie, KpiRupee } from '../../../components/KpiGlyphs';
import { ApiError, apiGet } from '../../../lib/api';
import { getSession } from '../../../lib/auth';
import { TONE, handedRange, categoryLabel, formatDayLong, formatRange, ledgerPath, presetRange } from '../../../lib/accountsApi';
import { formatPrice } from '../priceFormat';
import { PAYMENT_METHOD_LABEL, PAYMENT_METHOD_OPTIONS } from '../paymentMethods';
import { Chip, ChipRow, DateRangeBar, ExportButtons, Pill, Stat, StatRow } from './AccountsKit';
import EntryDetailModal, { FullView } from './EntryDetailModal';
import VoucherModal from './VoucherModal';

const ExpensesPanel = lazy(() => import('../ExpensesPanel'));

const STATUS_TONE = { PAID: 'good', PARTIAL: 'low', PENDING: 'bad' };
const statusLabel = (s) => (s ? s[0] + s.slice(1).toLowerCase() : '');
const n = (v) => Number(v) || 0;

const cancelled = (e) => e.status === 'CANCELLED';
const modeOf = (e) => (e.mode ? PAYMENT_METHOD_LABEL[e.mode] || e.mode : '');
const originOf = (e) => (cancelled(e) ? 'Cancelled' : e.isManual ? 'Manual' : 'App');
// How a sale was paid: every method used, plus "Credit" for an unpaid part.
const paidBy = (e) => [...(e.modes || []).map((m) => PAYMENT_METHOD_LABEL[m] || m), ...(e.onCredit ? ['Credit'] : [])].join(', ');

// Columns per ledger, copied from the mobile/desktop app so the two read alike.
// `get` returns a number for money columns (blank when zero) and text otherwise;
// `total` reads the column's figure from a totals object.
const money = (key) => (t) => n(t?.[key]);
function columnsFor(kind) {
  switch (kind) {
    case 'money':
      return [
        { label: 'Document', flex: 140, get: (e) => e.docNo || '', primary: true },
        { label: 'Party', flex: 150, get: (e) => e.party || '', primary: true },
        { label: 'Kind', flex: 90, get: (e) => categoryLabel(e.category) },
        { label: 'Details', flex: 160, get: (e) => e.description || '' },
        { label: 'Mode', flex: 80, get: modeOf },
        { label: 'Reference', flex: 110, get: (e) => e.reference || '' },
        { label: 'Money in', flex: 110, money: true, get: (e) => (e.direction === 'IN' ? n(e.amount) : 0), total: money('in'), cls: 'acc-in', sign: '+ ' },
        { label: 'Money out', flex: 110, money: true, get: (e) => (e.direction === 'OUT' ? n(e.amount) : 0), total: money('out'), cls: 'acc-out', sign: '- ' },
        { label: 'Origin', flex: 90, get: originOf },
      ];
    case 'expenses':
      return [
        { label: 'Voucher', flex: 140, get: (e) => e.docNo || '', primary: true },
        { label: 'Vendor', flex: 140, get: (e) => e.party || '', primary: true },
        { label: 'Category', flex: 115, get: (e) => categoryLabel(e.category) },
        { label: 'Details', flex: 160, get: (e) => e.description || '' },
        { label: 'Mode', flex: 75, get: modeOf },
        { label: 'Status', flex: 90, get: (e) => e.paymentStatus || '' },
        { label: 'Amount', flex: 105, money: true, get: (e) => n(e.amount), total: money('amount') },
        { label: 'Paid', flex: 105, money: true, get: (e) => n(e.paid), total: money('paid') },
        { label: 'Due', flex: 105, money: true, get: (e) => n(e.amount) - n(e.paid), total: money('due') },
      ];
    case 'gst':
      return [
        { label: 'Bill no.', flex: 140, get: (e) => e.docNo || '', primary: true },
        { label: 'Customer', flex: 160, get: (e) => e.party || '', primary: true },
        { label: 'Category', flex: 100, get: (e) => categoryLabel(e.category) },
        { label: 'Taxable value', flex: 120, money: true, get: (e) => n(e.taxable), total: money('taxable') },
        { label: 'CGST', flex: 100, money: true, get: (e) => n(e.cgst), total: money('cgst') },
        { label: 'SGST', flex: 100, money: true, get: (e) => n(e.sgst), total: money('sgst') },
        { label: 'Total GST', flex: 110, money: true, get: (e) => n(e.tax), total: money('tax') },
        { label: 'Non-GST', flex: 100, money: true, get: (e) => n(e.nonGst), total: money('nonGst') },
        { label: 'Round off', flex: 90, money: true, get: (e) => n(e.roundOff), total: money('roundOff') },
        { label: 'Bill amount', flex: 120, money: true, get: (e) => n(e.amount), total: money('amount') },
      ];
    default:
      return [
        { label: 'Bill no.', flex: 150, get: (e) => e.docNo || '', primary: true },
        { label: 'Customer', flex: 140, get: (e) => e.party || '', primary: true },
        { label: 'Category', flex: 100, get: (e) => categoryLabel(e.category) },
        { label: 'Taxable value', flex: 115, money: true, get: (e) => n(e.taxable), total: money('taxable') },
        { label: 'GST', flex: 90, money: true, get: (e) => n(e.tax), total: money('tax') },
        { label: 'Non-GST', flex: 100, money: true, get: (e) => n(e.nonGst), total: money('nonGst') },
        { label: 'Round off', flex: 90, money: true, get: (e) => n(e.roundOff), total: money('roundOff') },
        { label: 'Amount', flex: 110, money: true, get: (e) => n(e.amount), total: money('amount') },
        { label: 'Paid by', flex: 130, get: paidBy },
        { label: 'Origin', flex: 90, get: originOf },
      ];
  }
}

const shown = (c, value) => (c.money ? (value ? `${c.sign || ''}${formatPrice(value)}` : '') : value);

function summaryFor(kind, t) {
  const v = (k) => n(t?.[k]);
  switch (kind) {
    case 'sales':
      return [
        <Stat key="a" label="Sales" value={formatPrice(v('amount'))} glyph={KpiRupee} />,
        <Stat key="b" label="GST in sales" value={formatPrice(v('tax'))} glyph={KpiPie} />,
        v('nonGst') !== 0 && <Stat key="c" label="Liquor / drinks (non-GST)" value={formatPrice(v('nonGst'))} glyph={KpiFunnel} />,
      ];
    case 'money':
      return [
        <Stat key="a" label="Money in" value={formatPrice(v('in'))} glyph={KpiCheck} tone={TONE.in} />,
        <Stat key="b" label="Money out" value={formatPrice(v('out'))} glyph={KpiClock} tone={TONE.out} />,
        <Stat key="c" label="Net" value={formatPrice(v('net'))} glyph={KpiRupee} />,
      ];
    case 'expenses':
      return [
        <Stat key="a" label="Spent" value={formatPrice(v('amount'))} glyph={KpiPie} />,
        <Stat key="b" label="Paid" value={formatPrice(v('paid'))} glyph={KpiCheck} tone={TONE.in} />,
        <Stat key="c" label="Still to pay" value={formatPrice(v('due'))} glyph={KpiClock} tone={TONE.wait} />,
      ];
    default:
      return [
        <Stat key="a" label="Taxable value" value={formatPrice(v('taxable'))} glyph={KpiRupee} />,
        <Stat key="b" label="CGST" value={formatPrice(v('cgst'))} glyph={KpiPie} />,
        <Stat key="c" label="SGST" value={formatPrice(v('sgst'))} glyph={KpiPie} />,
        v('nonGst') !== 0 && <Stat key="d" label="Liquor / drinks (non-GST)" value={formatPrice(v('nonGst'))} glyph={KpiFunnel} />,
        v('nonGstBillValue') !== 0 && <Stat key="e" label="In taxable value: non-GST bills" value={formatPrice(v('nonGstBillValue'))} glyph={KpiClock} tone={TONE.wait} />,
      ];
  }
}

function daySub(kind, t) {
  switch (kind) {
    case 'money':
      return `In ${formatPrice(n(t?.in))} · Out ${formatPrice(n(t?.out))}`;
    case 'expenses':
      return `Spent ${formatPrice(n(t?.amount))}`;
    case 'gst':
      return `GST ${formatPrice(n(t?.tax))}`;
    default:
      return formatPrice(n(t?.amount));
  }
}

function usePhone() {
  const query = '(max-width: 800px)';
  const [phone, setPhone] = useState(() => window.matchMedia(query).matches);
  useEffect(() => {
    const mq = window.matchMedia(query);
    const on = (e) => setPhone(e.matches);
    mq.addEventListener('change', on);
    return () => mq.removeEventListener('change', on);
  }, []);
  return phone;
}

// One Accounts ledger (sales, money in & out, expenses or GST) read from the
// server for a date range, shown day by day with filters. App-generated entries
// are read-only; entries typed in by hand can be edited, received or cancelled.
export default function LedgerPage({ kind, title, hint, lodge, onOpenSection, onBillStay, onBillEvent }) {
  const token = getSession()?.token;
  const phone = usePhone();
  const [range, setRange] = useState(() => handedRange() || { preset: 'This month', ...presetRange('This month') });
  const [search, setSearch] = useState('');
  const [q, setQ] = useState('');
  const [category, setCategory] = useState(null); // sales/gst category, money source, or expense categoryId
  const [mode, setMode] = useState('');
  const [direction, setDirection] = useState('');
  const [status, setStatus] = useState('');
  const [showCancelled, setShowCancelled] = useState(false);
  const [data, setData] = useState(null);
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(true);
  const [reload, setReload] = useState(0);
  const [voucher, setVoucher] = useState(null); // { type, voucher? }
  const [choosing, setChoosing] = useState(false);
  const [notice, setNotice] = useState('');
  const [selected, setSelected] = useState(null); // entry shown in the detail pop-up
  const [expensePopup, setExpensePopup] = useState(null); // { id } of an expense; no id = new one
  // A full record opened from the pop-up lives in the history entry, so the
  // browser's Back closes it and the ledger is as it was left.
  const navigate = useNavigate();
  const location = useLocation();
  const view = location.state?.ledgerView;
  const openView = (next) => navigate({ search: location.search }, { state: { ledgerView: next }, replace: Boolean(view) });
  const closeView = () => navigate(-1);
  const closeEntry = useCallback(() => setSelected(null), []);

  const columns = useMemo(() => columnsFor(kind), [kind]);
  const canAdd = kind !== 'gst';

  // Search applies a moment after typing stops.
  useEffect(() => {
    const t = setTimeout(() => setQ(search.trim()), 350);
    return () => clearTimeout(t);
  }, [search]);

  const query = useMemo(
    () => ({
      from: range.from,
      to: range.to,
      q,
      category: kind === 'sales' || kind === 'gst' ? category : null,
      categoryId: kind === 'expenses' ? category : null,
      source: kind === 'money' ? category : null,
      mode: kind === 'money' ? mode : '',
      direction: kind === 'money' ? direction : '',
      status: kind === 'expenses' ? status : '',
      includeCancelled: showCancelled && (kind === 'sales' || kind === 'money'),
    }),
    [kind, range.from, range.to, q, category, mode, direction, status, showCancelled]
  );

  useEffect(() => {
    let ignore = false;
    apiGet(ledgerPath(kind, query), { token })
      .then((res) => {
        if (ignore) return;
        setData(res);
        setError('');
      })
      .catch((err) => !ignore && setError(err instanceof ApiError ? err.message : 'Could not load this ledger.'))
      .finally(() => !ignore && setLoading(false));
    return () => {
      ignore = true;
    };
  }, [kind, query, token, reload]);

  const refresh = useCallback(() => setReload((x) => x + 1), []);
  // Whatever was done in the full record may have changed the figures.
  const wasViewing = useRef(false);
  useEffect(() => {
    if (view) wasViewing.current = true;
    else if (wasViewing.current) {
      wasViewing.current = false;
      refresh();
    }
  }, [view, refresh]);
  const activeFilters = (direction ? 1 : 0) + (mode ? 1 : 0) + (status ? 1 : 0) + (showCancelled ? 1 : 0);
  const filtered = Boolean(q) || category != null || activeFilters > 0;
  const clearFilters = () => {
    setDirection('');
    setMode('');
    setStatus('');
    setShowCancelled(false);
  };

  // Manual entries open the voucher form; expense rows open the Expenses page's
  // own form as a pop-up here.
  const editEntry = async (e) => {
    if (!e.isManual) {
      // In Income & Expense the id is the payment's, so that one still goes to the page.
      if (kind !== 'expenses') return onOpenSection?.('expenses');
      setSelected(null);
      return setExpensePopup({ id: e.sourceId });
    }
    try {
      const res = await apiGet(`/accounts/vouchers/${e.voucherId}`, { token });
      setVoucher({ type: res.voucher.type, voucher: res.voucher });
    } catch (err) {
      setNotice(err instanceof ApiError ? err.message : 'Could not open that voucher.');
    }
  };

  // What the detail pop-up can do with an entry, besides being read and linked from.
  const actionFor = (e) => {
    if (cancelled(e)) return null;
    if (e.isManual && e.voucherId) return { label: 'Edit voucher', run: () => editEntry(e) };
    // Only in the expense book: in Income & Expense the id is the payment's, not the expense's.
    if (kind === 'expenses' && e.sourceId) return { label: 'Edit expense', run: () => editEntry(e) };
    return null;
  };
  const action = selected && actionFor(selected);

  const add = () => {
    if (kind === 'sales') setVoucher({ type: 'SALE' });
    else if (kind === 'money') setChoosing(true);
    else setExpensePopup({});
  };

  const getTable = () => ({
    title,
    // A filtered file must not pass for the whole book.
    period: `${formatRange(range.from, range.to)}${filtered ? ' (filtered)' : ''}`,
    fileName: `${title.replace(/&/g, 'and').replace(/\s+/g, '-')}-${range.from}-to-${range.to}`,
    lodgeName: lodge?.name,
    columns: [{ label: 'Date', flex: 80 }, ...columns.map((c) => ({ label: c.label, flex: c.flex, money: c.money }))],
    rows: (data?.days || []).flatMap((d) =>
      d.entries.map((e) => [d.date, ...columns.map((c) => (c.money ? (c.get(e) === 0 ? '' : c.get(e)) : c.label === 'Status' ? statusLabel(c.get(e)) : c.get(e)))])
    ),
    totals: ['Total', ...columns.map((c) => (c.total ? c.total(data?.totals?.all) || '' : ''))],
  });

  // The sections this property sells always get a chip, with 0 when nothing was
  // sold in the period, so an empty Bar reads as "none" rather than "missing".
  const chips = useMemo(() => {
    const list = [...(data?.categories || [])];
    if (kind === 'sales' || kind === 'gst') {
      const expected = [['ROOM', lodge?.hasRooms], ['RESTAURANT', lodge?.servesFood], ['BAR', lodge?.hasBar], ['EVENT', lodge?.hasEvents], ['OTHER', lodge?.hasOtherServices]];
      for (const [key, on] of expected) if (on && !list.some((c) => c.key === key)) list.push({ key, count: 0, amount: 0 });
    }
    return list;
  }, [data, kind, lodge]);

  const days = data?.days || [];
  const totals = data?.totals?.all;
  const count = n(totals?.count);

  const cell = (c, e) => {
    const value = c.get(e);
    if (c.label === 'Origin') return <Pill tone={value === 'Cancelled' ? 'bad' : value === 'Manual' ? 'info' : 'off'}>{value}</Pill>;
    if (c.label === 'Status') return value ? <Pill tone={STATUS_TONE[value] || 'off'}>{statusLabel(value)}</Pill> : null;
    return shown(c, value);
  };

  return (
    <div>
      {kind !== 'expenses' && (
      <div className="acc-heading">
        <div>
          <h2 className="acc-heading__title">{title}</h2>
          <p className="acc-heading__sub">{hint}{data ? ` · ${count} ${count === 1 ? 'entry' : 'entries'}` : ''}</p>
        </div>
        <div className="acc-heading__end">
          <ExportButtons getTable={getTable} disabled={!days.length} />
          {canAdd && (
            <MotionButton type="button" className="btn-accent btn-sheen" onClick={add}>
              {kind === 'expenses' ? '+ New expense' : '+ Add voucher'}
            </MotionButton>
          )}
        </div>
      </div>
      )}

      {notice && <div className="form-banner form-banner--error">{notice}</div>}

      <div className="acc-filterbar">
      <div className="inv-bar">
        <div className="inv-bar__row asset-toolbar-row">
          <div className="asset-toolbar-row__filters">
            <div className="inv-search">
              <span className="inv-search__icon" />
              <input placeholder="Search name, bill number or note" value={search} onChange={(e) => setSearch(e.target.value)} />
            </div>
            <DateRangeBar value={range} onChange={setRange} />
            {kind === 'expenses' && (
              <select className="asset-category-filter" aria-label="Payment status" value={status} onChange={(e) => setStatus(e.target.value)}>
                <option value="">Any status</option>
                <option value="PAID">Paid</option>
                <option value="PARTIAL">Partly paid</option>
                <option value="PENDING">Pending</option>
              </select>
            )}
            {kind !== 'gst' && kind !== 'expenses' && (
              <FilterPopover count={activeFilters} onClear={clearFilters}>
                {kind === 'money' && (
                  <>
                    <div className="field">
                      <label htmlFor="lf-dir">Money</label>
                      <select id="lf-dir" value={direction} onChange={(e) => setDirection(e.target.value)}>
                        <option value="">In and out</option>
                        <option value="IN">Money in</option>
                        <option value="OUT">Money out</option>
                      </select>
                    </div>
                    <div className="field">
                      <label htmlFor="lf-mode">Paid by</label>
                      <select id="lf-mode" value={mode} onChange={(e) => setMode(e.target.value)}>
                        <option value="">Any mode</option>
                        {PAYMENT_METHOD_OPTIONS.map(([key, label]) => (
                          <option key={key} value={key}>{label}</option>
                        ))}
                      </select>
                    </div>
                  </>
                )}
                {kind === 'expenses' && (
                  <div className="field">
                    <label htmlFor="lf-status">Payment status</label>
                    <select id="lf-status" value={status} onChange={(e) => setStatus(e.target.value)}>
                      <option value="">Any status</option>
                      <option value="PAID">Paid</option>
                      <option value="PARTIAL">Partly paid</option>
                      <option value="PENDING">Pending</option>
                    </select>
                  </div>
                )}
                {(kind === 'sales' || kind === 'money') && (
                  <label className="acc-form__note" style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
                    <input type="checkbox" checked={showCancelled} onChange={(e) => setShowCancelled(e.target.checked)} />
                    Show cancelled vouchers
                  </label>
                )}
              </FilterPopover>
            )}
            {kind === 'expenses' && (
              <div className="acc-heading__end acc-filterbar__actions">
                <ExportButtons getTable={getTable} disabled={!days.length} />
                {canAdd && (
                  <MotionButton type="button" className="btn-accent btn-sheen" onClick={add}>
                    + New expense
                  </MotionButton>
                )}
              </div>
            )}
          </div>
        </div>
      </div>

      {data && chips.length > 0 && (
        <ChipRow>
          <Chip on={category == null} onClick={() => setCategory(null)}>
            {kind === 'money' ? 'All kinds' : 'All'}
          </Chip>
          {chips.map((c) => {
            const value = kind === 'expenses' ? c.id : c.key;
            return (
              <Chip key={`${c.key}-${c.id ?? ''}`} on={category === value} count={c.count} onClick={() => setCategory(value)}>
                {categoryLabel(c.key)}
              </Chip>
            );
          })}
        </ChipRow>
      )}
      </div>

      {data && <StatRow>{summaryFor(kind, totals).filter(Boolean)}</StatRow>}

      {error ? (
        <div className="dash-card">
          <div className="dash-state">
            <p>{error}</p>
            <button type="button" className="btn-secondary" onClick={refresh}>
              Try again
            </button>
          </div>
        </div>
      ) : loading && !data ? (
        <div className="dash-card">
          <div className="dash-state">Loading…</div>
        </div>
      ) : days.length === 0 ? (
        <p className="inv-panel__hint">Nothing for these dates. Try another date range or clear the filters.</p>
      ) : phone ? (
        <ul className="acc-cards">
          {days.map((d) => (
            <li key={d.date}>
              <div className="acc-cards__day">
                <span>{formatDayLong(d.date)}</span>
                <span>{daySub(kind, d.totals)}</span>
              </div>
              <ul className="acc-cards">
                {d.entries.map((e, i) => (
                  <EntryCard key={i} kind={kind} e={e} onOpen={() => setSelected(e)} />
                ))}
              </ul>
            </li>
          ))}
          {n(data.totals?.manual?.count) > 0 && <p className="acc-form__note">Includes entries typed in by hand (marked Manual).</p>}
        </ul>
      ) : (
        <div className="asset-table-wrap acc-ledger-wrap">
          <table className="asset-table finance-table acc-ledger">
            <thead>
              <tr>
                {columns.map((c) => (
                  <th key={c.label} className={c.money ? 'is-right' : ''}>{c.label}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {days.map((d) => (
                <DayRows key={d.date} day={d} columns={columns} cell={cell} onSelect={setSelected} />
              ))}
            </tbody>
            <tfoot>
              <tr className="acc-total">
                {columns.map((c, i) => (
                  <td key={c.label} className={c.money ? 'is-right' : ''}>
                    {i === 0 ? 'Total' : c.total ? (c.total(totals) ? formatPrice(c.total(totals)) : '') : ''}
                  </td>
                ))}
              </tr>
            </tfoot>
          </table>
        </div>
      )}

      {choosing && (
        <ActionModal open tone="brand" title="Add a voucher" confirmLabel="Close" cancelLabel={null} onConfirm={() => setChoosing(false)} onCancel={() => setChoosing(false)}>
          <div className="acc-people">
            <button type="button" className="acc-person" style={{ cursor: 'pointer', font: 'inherit' }} onClick={() => { setChoosing(false); setVoucher({ type: 'RECEIPT' }); }}>
              <span className="acc-person__body" style={{ textAlign: 'left' }}>
                <span className="acc-person__name">Money received</span>
                <span className="acc-person__sub" style={{ display: 'block' }}>Cash or a payment not on a bill</span>
              </span>
            </button>
            <button type="button" className="acc-person" style={{ cursor: 'pointer', font: 'inherit' }} onClick={() => { setChoosing(false); setVoucher({ type: 'PAYMENT' }); }}>
              <span className="acc-person__body" style={{ textAlign: 'left' }}>
                <span className="acc-person__name">Money paid</span>
                <span className="acc-person__sub" style={{ display: 'block' }}>Cash or a payment you made</span>
              </span>
            </button>
          </div>
        </ActionModal>
      )}

      {selected && !view && (
        <EntryDetailModal
          key={`${selected.sourceType}-${selected.sourceId}`}
          entry={selected}
          head={entryHead(kind, selected)}
          action={action}
          onView={openView}
          onClose={closeEntry}
        />
      )}

      {expensePopup && (
        <Suspense fallback={null}>
          <ExpensesPanel
            modalOnly
            openExpenseId={expensePopup.id}
            onClose={() => {
              setExpensePopup(null);
              refresh();
            }}
          />
        </Suspense>
      )}

      {view && <FullView view={view} lodge={lodge} onClose={closeView} onView={openView} onBillStay={onBillStay} onBillEvent={onBillEvent} />}

      {voucher && (
        <VoucherModal
          key={voucher.voucher?.id ?? voucher.type}
          type={voucher.type}
          voucher={voucher.voucher}
          onClose={() => setVoucher(null)}
          onSaved={() => {
            setVoucher(null);
            refresh();
          }}
        />
      )}
    </div>
  );
}

// What the ledger itself knows about a row, laid out for the pop-up: the header,
// then the label/value lines. Empty and zero figures are left out.
function entryHead(kind, e) {
  const rupees = (v) => (n(v) !== 0 ? formatPrice(n(v)) : '');
  const isIn = e.direction === 'IN';
  const isOut = e.direction === 'OUT';
  const rows = [
    ['Details', e.description],
    ['Paid by', paidBy(e) || modeOf(e)],
    ['Reference', e.reference],
    ['Taxable value', rupees(e.taxable)],
    ['CGST', rupees(e.cgst)],
    ['SGST', rupees(e.sgst)],
    // A manual sale carries its GST as one figure.
    ['GST', !n(e.cgst) && !n(e.sgst) ? rupees(e.tax) : ''],
    ['Non-GST', rupees(e.nonGst)],
    ['Round off', rupees(e.roundOff)],
    ['Paid', rupees(e.paid)],
    ['Due', kind === 'expenses' ? rupees(n(e.amount) - n(e.paid)) : ''],
  ].filter(([, value]) => value);
  const pills = [
    ['info', categoryLabel(e.category)],
    [isIn ? 'good' : 'bad', isIn ? 'Money in' : isOut ? 'Money out' : ''],
    [STATUS_TONE[e.paymentStatus] || 'off', statusLabel(e.paymentStatus)],
    [cancelled(e) ? 'bad' : 'off', originOf(e)],
  ].filter(([, label]) => label);
  return {
    title: e.party || e.description || categoryLabel(e.category),
    amount: `${isIn ? '+ ' : isOut ? '- ' : ''}${formatPrice(n(e.amount))}`,
    pills,
    rows,
  };
}

function DayRows({ day, columns, cell, onSelect }) {
  const count = day.entries.length;
  return (
    <>
      <tr className="acc-day">
        {columns.map((c, i) => (
          <td key={c.label} className={c.money ? 'is-right' : ''}>
            {i === 0 ? formatDayLong(day.date) : i === 1 ? `${count} ${count === 1 ? 'entry' : 'entries'}` : c.total ? (c.total(day.totals) ? formatPrice(c.total(day.totals)) : '') : ''}
          </td>
        ))}
      </tr>
      {day.entries.map((e, i) => (
        <tr
          key={i}
          className={`acc-row--click${cancelled(e) ? ' acc-row--cancelled' : ''}`}
          tabIndex={0}
          onClick={() => onSelect(e)}
          onKeyDown={(ev) => ev.key === 'Enter' && onSelect(e)}
        >
          {columns.map((c) => (
            <td key={c.label} className={`${c.money ? 'is-right' : ''}${!cancelled(e) ? (c.cls ? ` ${c.cls}` : c.primary || c.money ? ' acc-strong' : '') : ''}`}>
              {cell(c, e)}
            </td>
          ))}
        </tr>
      ))}
    </>
  );
}

// Phone: one card per entry.
function EntryCard({ kind, e, onOpen }) {
  const isIn = e.direction === 'IN';
  const isOut = e.direction === 'OUT';
  const title = e.party || e.description || categoryLabel(e.category);
  const bits = [e.docNo, e.description && e.description !== title ? e.description : null, e.mode ? PAYMENT_METHOD_LABEL[e.mode] || e.mode : null, e.reference ? `Ref ${e.reference}` : null].filter(Boolean);
  const extra =
    kind === 'gst'
      ? [`Taxable ${formatPrice(n(e.taxable))} · CGST ${formatPrice(n(e.cgst))} · SGST ${formatPrice(n(e.sgst))}`, n(e.nonGst) !== 0 && `Non-GST ${formatPrice(n(e.nonGst))}`, n(e.roundOff) !== 0 && `Round off ${formatPrice(n(e.roundOff))}`].filter(Boolean).join(' · ')
      : kind === 'expenses'
        ? `Paid ${formatPrice(n(e.paid))} of ${formatPrice(n(e.amount))}`
        : kind === 'sales'
          ? [n(e.tax) > 0 && `incl. GST ${formatPrice(n(e.tax))}`, n(e.nonGst) !== 0 && `Non-GST ${formatPrice(n(e.nonGst))}`, n(e.roundOff) !== 0 && `Round off ${formatPrice(n(e.roundOff))}`, paidBy(e) && `Paid by ${paidBy(e)}`].filter(Boolean).join(' · ')
          : '';
  const amountClass = cancelled(e) ? '' : isIn ? 'acc-in' : isOut ? 'acc-out' : '';
  return (
    <li className="acc-card acc-card--click" tabIndex={0} onClick={onOpen} onKeyDown={(ev) => ev.key === 'Enter' && onOpen()}>
      <div>
        <div className="acc-card__title" style={cancelled(e) ? { textDecoration: 'line-through', color: 'var(--text-muted)' } : undefined}>{title}</div>
        {bits.length > 0 && <div className="acc-card__sub">{bits.join(' · ')}</div>}
        {extra && <div className="acc-card__sub">{extra}</div>}
        <div className="acc-card__tags">
          <Pill tone="info">{categoryLabel(e.category) || 'Payment'}</Pill>
          {kind === 'expenses' && e.paymentStatus && <Pill tone={STATUS_TONE[e.paymentStatus] || 'off'}>{statusLabel(e.paymentStatus)}</Pill>}
          {e.isManual && <Pill>Manual</Pill>}
          {cancelled(e) && <Pill tone="bad">Cancelled</Pill>}
        </div>
      </div>
      <span className={`acc-card__amount ${amountClass}`}>
        {isIn ? '+ ' : isOut ? '- ' : ''}
        {formatPrice(kind === 'gst' ? n(e.tax) : n(e.amount))}
      </span>
    </li>
  );
}
