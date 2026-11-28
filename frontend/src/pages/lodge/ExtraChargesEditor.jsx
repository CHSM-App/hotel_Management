import './ExtraChargesEditor.css';
import ExtraSuggestions from './ExtraSuggestions';

// Free-text extras the desk adds to a bill ("Extra 1 hour", 500). `rows` are the typed
// strings [{label, amount}]; `cleanExtras` (extraCharges.js) gives what is priced/sent.
export default function ExtraChargesEditor({ rows, onChange, suggestPath, token }) {
  const set = (i, patch) => onChange(rows.map((r, j) => (j === i ? { ...r, ...patch } : r)));
  return (
    <div className="extras-editor">
      <div className="extras-editor__head">
        <span>Extra charges</span>
        <button type="button" className="btn btn--ghost" onClick={() => onChange([...rows, { label: '', amount: '' }])}>
          + Add charge
        </button>
      </div>
      {suggestPath && <ExtraSuggestions path={suggestPath} token={token} rows={rows} onChange={onChange} />}
      {rows.map((row, i) => (
        <div className="extras-editor__row" key={i}>
          <input
            type="text"
            maxLength={100}
            placeholder="e.g. Extra 1 hour"
            aria-label="Extra charge name"
            value={row.label}
            onChange={(e) => set(i, { label: e.target.value })}
          />
          <input
            type="number"
            min="0"
            step="1"
            inputMode="decimal"
            placeholder="₹ Price"
            aria-label="Extra charge price"
            value={row.amount}
            onChange={(e) => set(i, { amount: e.target.value })}
          />
          <button
            type="button"
            className="btn btn--ghost"
            aria-label="Remove extra charge"
            onClick={() => onChange(rows.filter((_, j) => j !== i))}
          >
            ×
          </button>
        </div>
      ))}
    </div>
  );
}
