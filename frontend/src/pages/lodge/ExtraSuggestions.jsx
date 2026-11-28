import { useEffect, useState } from 'react';
import { apiGet } from '../../lib/api';
import './ExtraChargesEditor.css';

// One-tap chips for the extra charges this property has billed before
// ("Extra 1 hour · ₹500"), so the desk doesn't retype them. Picking one adds a
// row with the name and the price it was last billed at; ones already on the
// bill are hidden.
export default function ExtraSuggestions({ path, token, rows, onChange }) {
  const [list, setList] = useState([]);
  useEffect(() => {
    let live = true;
    apiGet(path, { token })
      .then((r) => live && setList(r.suggestions || []))
      .catch(() => {}); // suggestions are a nicety; never block billing on them
    return () => {
      live = false;
    };
  }, [path, token]);

  const used = new Set(rows.map((r) => r.label.trim().toLowerCase()));
  const shown = list.filter((s) => !used.has(s.label.trim().toLowerCase()));
  if (shown.length === 0) return null;
  return (
    <div className="extras-suggest" aria-label="Previously used extra charges">
      {shown.map((s) => (
        <button
          type="button"
          key={s.label}
          className="extras-suggest__chip"
          onClick={() => {
            // Fill a blank row if one is waiting, otherwise add a new one.
            const blank = rows.findIndex((r) => !r.label.trim() && !r.amount);
            const row = { label: s.label, amount: String(s.amount) };
            onChange(blank >= 0 ? rows.map((r, i) => (i === blank ? row : r)) : [...rows, row]);
          }}
        >
          {s.label} · ₹{s.amount}
        </button>
      ))}
    </div>
  );
}
