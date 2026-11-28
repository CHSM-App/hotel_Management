import { useState } from 'react';

// A selling size is just "quantity + unit" (60 ml, 1 bottle); that text is its name.
// ml per unit is what stock is deducted by. 'bottle' follows the product's bottle size.
const BASE = { ml: 1, cl: 10, oz: 29.5735, litre: 1000, bottle: 0 };
const KEY = 'bar.customUnits';

const loadCustom = () => {
  try {
    return JSON.parse(localStorage.getItem(KEY)) || [];
  } catch {
    return [];
  }
};

export const unitMl = (unit, bottleMl) =>
  unit === 'bottle' ? Number(bottleMl) || 0 : BASE[unit] ?? loadCustom().find((u) => u.name === unit)?.ml ?? 0;

// { qty, unit } -> what the API stores. ml is null when it cannot be worked out yet.
export function sizeOf({ qty, unit }, bottleMl) {
  const q = Number(qty);
  const ml = Math.round(q * unitMl(unit, bottleMl));
  return { label: `${q} ${unit === 'bottle' && q !== 1 ? 'bottles' : unit}`, ml: q > 0 && ml > 0 ? ml : null };
}

// Quantity box + unit dropdown; "Other…" lets the desk define a unit once and reuse it.
export default function SizePicker({ value, onChange, bottleMl, autoFocus }) {
  const [custom, setCustom] = useState(loadCustom);
  const addUnit = () => {
    const name = (window.prompt('Unit name (e.g. glass, can, jug)') || '').trim().toLowerCase();
    if (!name || name in BASE || custom.some((u) => u.name === name)) return name && onChange({ ...value, unit: name });
    const ml = Number(window.prompt(`How many ml in one ${name}?`));
    if (!(ml > 0)) return;
    const next = [...custom, { name, ml }];
    localStorage.setItem(KEY, JSON.stringify(next));
    setCustom(next);
    onChange({ ...value, unit: name });
  };
  return (
    <>
      <input className="bar-input" type="number" min="0" step="any" autoFocus={autoFocus} aria-label="Quantity" placeholder="Qty" value={value.qty} onChange={(e) => onChange({ ...value, qty: e.target.value })} />
      <select className="bar-input" aria-label="Unit" value={value.unit} onChange={(e) => (e.target.value === '__new' ? addUnit() : onChange({ ...value, unit: e.target.value }))}>
        {[...Object.keys(BASE), ...custom.map((u) => u.name)].map((u) => <option key={u} value={u}>{u}</option>)}
        <option value="__new">Other…</option>
      </select>
    </>
  );
}
