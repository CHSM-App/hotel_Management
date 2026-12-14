import { useState } from 'react';
import { CountText } from '../AnalyticsCharts';
import { KpiWave } from '../../../components/KpiGlyphs';
import { RANGE_PRESETS, formatRange, presetRange } from '../../../lib/accountsApi';
import { downloadTableExcel, downloadTablePdf } from '../../../lib/exportTable';
import '../forms.css';
import '../InventoryPanel.css';
import '../AnalyticsCharts.css';
import '../FinanceTabs.css';
import './accounts.css';

// The few pieces every Accounts screen shares, built from the dashboard's own
// classes (kpi-card, inv-bar, inv-tag, finance-table) so the section reads as
// part of the same product as Expenses and Reports.

// One headline figure. `value` is a ready-formatted string (so it can count up);
// `glyph` is one of the KpiGlyphs. Clickable when `onClick` is given.
export function Stat({ label, value, sub, glyph: Glyph, tone, onClick }) {
  const body = (
    <>
      <KpiWave />
      {Glyph && (
        <span className="kpi-card__badge" aria-hidden="true">
          <Glyph />
        </span>
      )}
      <div className="kpi-card__main">
        <span className="kpi-label">{label}</span>
        <span className="kpi-value">
          <CountText value={value} />
        </span>
        {sub && <span className="kpi-sub">{sub}</span>}
      </div>
    </>
  );
  const cls = `kpi-card kpi-card--tone ${tone || ''}${onClick ? ' acc-stat--link' : ''}`;
  return onClick ? (
    <button type="button" className={cls} onClick={onClick}>
      {body}
    </button>
  ) : (
    <div className={cls}>{body}</div>
  );
}

export function StatRow({ children }) {
  return (
    <div className="kpi-row acc-stats" style={{ marginBottom: 16 }}>
      {children}
    </div>
  );
}

// A status badge. tone: good | low | bad | info | off
export function Pill({ tone = 'off', children }) {
  return <span className={`inv-tag inv-tag--${tone}`}>{children}</span>;
}

// A filter chip with an optional count.
export function Chip({ on, count, children, onClick }) {
  return (
    <button type="button" className={`acc-chip${on ? ' acc-chip--on' : ''}`} aria-pressed={on} onClick={onClick}>
      {children}
      {count != null && <span className="acc-chip__count">{count}</span>}
    </button>
  );
}

export function ChipRow({ children }) {
  return <div className="acc-chips">{children}</div>;
}

// A titled card of label/amount rows, optionally opening somewhere on click.
export function Panel({ title, rows, empty, onClick, tone }) {
  return (
    <section className={`dash-card acc-panel ${tone || ''}${onClick ? ' acc-panel--link' : ''}`}>
      <header className="acc-panel__head">
        {onClick ? (
          <button type="button" className="acc-panel__title acc-panel__title--btn" onClick={onClick}>
            {title}
            <span aria-hidden="true"> ›</span>
          </button>
        ) : (
          <h3 className="acc-panel__title">{title}</h3>
        )}
      </header>
      {empty && rows.length === 0 && <p className="inv-panel__hint">{empty}</p>}
      <ul className="acc-panel__rows">
        {rows.map((r, i) => (
          <li key={i}>
            <span className="acc-panel__label">{r.label}</span>
            <span className="acc-panel__amount">{r.amount}</span>
          </li>
        ))}
      </ul>
    </section>
  );
}

export function PanelGrid({ children }) {
  return <div className="acc-panels">{children}</div>;
}

// Quick ranges plus a custom pair of dates, as one control. `value` is
// { preset, from, to }; every change hands back the whole thing.
export function DateRangeBar({ value, onChange, presets = RANGE_PRESETS }) {
  const pick = (preset) => {
    if (preset === 'Custom') onChange({ ...value, preset });
    else onChange({ preset, ...presetRange(preset) });
  };
  return (
    <div className="acc-range">
      <select className="asset-category-filter" aria-label="Date range" value={value.preset} onChange={(e) => pick(e.target.value)}>
        {presets.map((p) => (
          <option key={p}>{p}</option>
        ))}
        <option>Custom</option>
      </select>
      {value.preset === 'Custom' ? (
        <div className="asset-toolbar-row__date-pair">
          <input type="date" aria-label="From date" value={value.from} max={value.to || undefined} onChange={(e) => e.target.value && onChange({ ...value, from: e.target.value })} />
          <input type="date" aria-label="To date" value={value.to} min={value.from || undefined} onChange={(e) => e.target.value && onChange({ ...value, to: e.target.value })} />
        </div>
      ) : (
        <span className="acc-range__text">{formatRange(value.from, value.to)}</span>
      )}
    </div>
  );
}

// Excel / PDF of whatever `getTable()` returns (the table exactly as shown).
export function ExportButtons({ getTable, disabled }) {
  const [busy, setBusy] = useState('');
  const [error, setError] = useState('');
  const run = async (kind, fn) => {
    setBusy(kind);
    setError('');
    try {
      await fn(getTable());
    } catch {
      setError('Could not build the file.');
    } finally {
      setBusy('');
    }
  };
  return (
    <div className="acc-export">
      <button type="button" className="btn-secondary reports-panel__compact-btn" disabled={disabled || Boolean(busy)} onClick={() => run('xlsx', downloadTableExcel)}>
        {busy === 'xlsx' ? 'Preparing…' : 'Excel'}
      </button>
      <button type="button" className="btn-secondary reports-panel__compact-btn" disabled={disabled || Boolean(busy)} onClick={() => run('pdf', downloadTablePdf)}>
        {busy === 'pdf' ? 'Preparing…' : 'PDF'}
      </button>
      {error && <span className="acc-export__error">{error}</span>}
    </div>
  );
}

export function PageHeading({ title, subtitle, children }) {
  return (
    <div className="acc-heading">
      <div>
        <h2 className="acc-heading__title">{title}</h2>
        {subtitle && <p className="acc-heading__sub">{subtitle}</p>}
      </div>
      {children && <div className="acc-heading__end">{children}</div>}
    </div>
  );
}

// Round initials badge for people (employees).
export function Avatar({ name }) {
  const parts = String(name || '').trim().split(/\s+/).filter(Boolean);
  const initials = parts.length ? (parts[0][0] + (parts.length > 1 ? parts[parts.length - 1][0] : '')).toUpperCase() : '?';
  return (
    <span className="acc-avatar" aria-hidden="true">
      {initials}
    </span>
  );
}
