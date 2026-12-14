import { useEffect, useState } from 'react';
import { formatPrice } from './priceFormat';
import { FullView } from './accounts/EntryDetailModal';

// "Where did the money come from": Room, Restaurant, Bar, Events and Other
// services side by side. The same table on Overview, Tax & GST and Profit &
// Loss, fed by the same server calculation, so the three always agree.
// With `bills` given, clicking a section lists its bills.
export default function SalesBySection({ data, title = 'Sales by section', note, bills, lodge }) {
  const [section, setSection] = useState(null);
  if (!data) return null;
  // `null` as a label means every bill.
  const open = (label) => bills && { onClick: () => setSection({ label }), style: { cursor: 'pointer' } };
  const name = (text) =>
    bills ? (
      <button type="button" style={{ background: 'none', border: 0, padding: 0, font: 'inherit', color: 'inherit', textDecoration: 'underline', cursor: 'pointer' }}>
        {text}
      </button>
    ) : (
      text
    );
  const rows = data.rows.filter((r) => r.bills > 0);
  const money = (v) => formatPrice(v);
  const cells = (r) => (
    <>
      <td className="dash-table__num">{r.bills}</td>
      <td className="dash-table__num">{money(r.taxable)}</td>
      <td className="dash-table__num">{money(r.gst)}</td>
      <td className="dash-table__num">{money(r.nonGst)}</td>
      <td className="dash-table__num"><b>{money(r.billed)}</b></td>
      <td className="dash-table__num">{money(r.netRevenue)}</td>
    </>
  );
  return (
    <>
      <p className="reports-panel__section-label">{title}</p>
      <div className="dash-card">
        {rows.length === 0 ? (
          <div className="dash-state">No bills issued in this period.</div>
        ) : (
          <div className="dash-table-scroll">
            <table className="dash-table">
              <thead>
                <tr>
                  <th>Section</th>
                  <th className="dash-table__num">Bills</th>
                  <th className="dash-table__num">Taxable value</th>
                  <th className="dash-table__num">GST</th>
                  <th className="dash-table__num">Liquor / drinks (non-GST)</th>
                  <th className="dash-table__num">Total billed</th>
                  <th className="dash-table__num">Earned (without tax)</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={r.stream} {...open(r.label)}>
                    <td>{name(r.label)}</td>
                    {cells(r)}
                  </tr>
                ))}
                <tr {...open(null)}>
                  <td><b>{name('All sections')}</b></td>
                  {cells(data.totals)}
                </tr>
                {data.roundOff !== 0 && (
                  <tr>
                    <td colSpan={5}>Round off on bills</td>
                    <td className="dash-table__num">{money(data.roundOff)}</td>
                    <td />
                  </tr>
                )}
                <tr>
                  <td colSpan={5}><b>Total of all bills</b></td>
                  <td className="dash-table__num"><b>{money(data.totalBilled)}</b></td>
                  <td />
                </tr>
              </tbody>
            </table>
          </div>
        )}
        <div className="analytics-card-meta">
          {note ||
            'Counted by bill date. One bill can cover several sections, so section bill counts can add to more than the total. Taxable value + GST + liquor/drinks = total billed. "Earned" removes GST and the bar tax.'}
        </div>
      </div>
      {section && (
        <SectionBills
          label={section.label}
          bills={section.label ? bills.filter((b) => b.sections?.includes(section.label)) : bills}
          lodge={lodge}
          onClose={() => setSection(null)}
        />
      )}
    </>
  );
}

const billDay = (v) => (v ? new Date(v).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' }) : '');

function SectionBills({ label, bills, lodge, onClose }) {
  const [view, setView] = useState(null);

  useEffect(() => {
    if (view) return undefined;
    const onKey = (e) => e.key === 'Escape' && onClose();
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [view, onClose]);

  // The list steps aside while a bill is open, so the two never fight over z-index.
  if (view) return <FullView view={view} lodge={lodge} onClose={() => setView(null)} onView={setView} />;

  const title = label || 'All sections';
  const count = `${bills.length} bill${bills.length === 1 ? '' : 's'}`;
  // What this list counts of a bill: the section's share, or all of it under "All sections".
  const amount = (b) => Number(b.sectionAmounts?.[label] ?? b.totalAmount ?? 0);
  const total = bills.reduce((sum, b) => sum + amount(b), 0);
  // The ledger pop-up's own frame (accounts.css), a little wider for a table.
  return (
    <div className="glass-backdrop acc-entry__backdrop" onClick={onClose}>
      <div className="glass-panel acc-entry" role="dialog" aria-modal="true" aria-label={`${title}, ${count}`} style={{ maxWidth: 820 }} onClick={(e) => e.stopPropagation()}>
        <header className="acc-entry__head" style={{ gridTemplateColumns: '1fr auto auto' }}>
          <div className="acc-entry__who">
            <h3>{title}</h3>
            <p>{count}</p>
          </div>
          <div className="acc-entry__who" style={{ textAlign: 'right' }}>
            <p>{label ? `${label} total` : 'Total of all bills'}</p>
            <h3>{formatPrice(total)}</h3>
          </div>
          <button type="button" className="acc-entry__close" aria-label="Close" onClick={onClose}>✕</button>
        </header>
        <div className="acc-entry__body">
          <div className="dash-table-scroll" style={{ overflow: 'auto', minHeight: 0 }}>
          <table className="dash-table">
            <thead>
              <tr>
                <th>Bill no.</th>
                <th>Guest</th>
                <th>Date</th>
                <th className="dash-table__num">Amount</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {bills.map((b) => {
                const also = (b.sections || []).filter((s) => s !== label);
                return (
                  <tr key={b.id}>
                    <td>{b.invoiceNumber}</td>
                    <td>
                      {b.guestName}
                      {(b.sections || []).length > 1 && (
                        <div className="reports-panel__hint">
                          {label ? `Bill total ${formatPrice(b.totalAmount)}, also has ` : ''}{also.join(', ')}
                        </div>
                      )}
                    </td>
                    <td>{billDay(b.createdAt)}</td>
                    <td className="dash-table__num">{formatPrice(amount(b))}</td>
                    <td>
                      {/* The server sends bar bills with a negative id. */}
                      <button type="button" className="btn-secondary reports-panel__compact-btn" onClick={() => setView({ type: b.id < 0 ? 'BAR_BILL' : 'INVOICE', id: Math.abs(b.id) })}>
                        View bill
                      </button>
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
          </div>
        </div>
      </div>
    </div>
  );
}
