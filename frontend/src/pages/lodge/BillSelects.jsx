import { PAPER_SIZES } from './billPaper';

// The compact dropdown form of the same choice. One component for the same
// reason as the grid below: it appears beside the Print button and inside the
// issue form's paper fold, and the two must always list the same stocks.
export function PaperSelect({ value, onChange }) {
  return (
    <label className="billing-panel__paper">
      <span className="billing-panel__paper-label">Paper</span>
      <select
        value={value}
        onChange={(e) => onChange(e.target.value)}
        aria-label="Paper size for printing and PDF"
      >
        {PAPER_SIZES.map((p) => (
          <option key={p.id} value={p.id}>
            {p.label} · {p.hint}
          </option>
        ))}
      </select>
    </label>
  );
}

// English or Marathi masthead. A dropdown rather than a flag toggle so the
// control names both states — a lone "मराठी" button reads as decoration to
// staff who don't know it is a switch.
export function BillLangSelect({ value, onChange }) {
  return (
    <label className="billing-panel__paper">
      <span className="billing-panel__paper-label">Language</span>
      <select value={value} onChange={(e) => onChange(e.target.value)} aria-label="Bill masthead language">
        <option value="en">English</option>
        <option value="mr">मराठी</option>
      </select>
    </label>
  );
}
