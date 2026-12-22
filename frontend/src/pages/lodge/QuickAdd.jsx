import { useEffect, useRef, useState } from 'react';
import { formatPrice } from './priceFormat';
import { matches, parseSearch } from './orderSearch';

// Keyboard order entry: type a dish, choose it with the arrows, Tab to the quantity,
// Enter to add. options: [{ line, label, search, price }]
export default function QuickAdd({ options, onAdd, onEmptyEnter, lines }) {
  const [text, setText] = useState('');
  const [picked, setPicked] = useState(null);
  const [active, setActive] = useState(0);
  const [open, setOpen] = useState(false);
  const [qty, setQty] = useState('1');
  const nameRef = useRef(null);
  const qtyRef = useRef(null);
  const boxRef = useRef(null);

  const { words } = parseSearch(text);
  const starts = (o) => Number(!o.label.toLowerCase().startsWith(words[0]));
  const found = open && !picked && words.length ? options.filter((o) => matches(words, o.search)).sort((a, b) => starts(a) - starts(b)).slice(0, 8) : [];

  // The box sits under the order's dishes: keep it and its suggestions in sight while typing.
  useEffect(() => {
    if (boxRef.current.contains(document.activeElement)) boxRef.current.scrollIntoView({ block: 'nearest' });
  }, [lines, text, found.length]);

  const pick = (o) => {
    setPicked(o);
    setText(o.label);
    qtyRef.current.focus();
  };
  const submit = () => {
    if (!picked) return nameRef.current.focus();
    onAdd(picked.line, Math.min(100, Math.max(1, parseInt(qty, 10) || 1)));
    setPicked(null);
    setText('');
    setQty('1');
    return nameRef.current.focus();
  };

  const nameKey = (e) => {
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      if (found.length) setActive((active + (e.key === 'ArrowDown' ? 1 : found.length - 1)) % found.length);
    } else if ((e.key === 'Enter' || (e.key === 'Tab' && !e.shiftKey)) && found.length) {
      e.preventDefault();
      pick(found[active] ?? found[0]);
    } else if (e.key === 'Enter') {
      e.preventDefault();
      if (!text.trim()) onEmptyEnter();
    } else if (e.key === 'Escape') {
      setText('');
      setPicked(null);
    }
  };
  // Tab adds too, but only with a dish chosen, so it never traps the keyboard.
  const qtyKey = (e) => {
    if (e.key !== 'Enter' && !(e.key === 'Tab' && !e.shiftKey && picked)) return;
    e.preventDefault();
    submit();
  };

  return (
    <div className="pos__quick" ref={boxRef}>
      <label className="pos__quick-name">Item
        <input ref={nameRef} autoFocus={window.innerWidth > 900} autoComplete="off" value={text} placeholder="Type a dish name"
          role="combobox" aria-expanded={found.length > 0} aria-controls="quickList" aria-autocomplete="list"
          aria-activedescendant={found.length ? `quick-${active}` : undefined}
          onChange={(e) => { setText(e.target.value); setPicked(null); setActive(0); setOpen(true); }}
          onFocus={(e) => { setOpen(true); e.target.select(); }} onBlur={() => setOpen(false)} onKeyDown={nameKey} />
      </label>
      <label className="pos__quick-qty">Qty
        <input ref={qtyRef} inputMode="numeric" maxLength={3} value={qty}
          onChange={(e) => setQty(e.target.value.replace(/\D/g, ''))} onFocus={(e) => e.target.select()} onKeyDown={qtyKey} />
      </label>
      <button type="button" className="pos__quick-add" disabled={!picked} onClick={submit}>Add</button>
      {open && !picked && words.length > 0 && (
        <ul className="pos__suggest" id="quickList" role="listbox" aria-label="Matching dishes">
          {found.map((o, n) => (
            // preventDefault keeps focus in the box, so the click is not lost to blur.
            <li key={o.line.key} id={`quick-${n}`} role="option" aria-selected={n === active}
              onMouseDown={(e) => e.preventDefault()} onMouseEnter={() => setActive(n)} onClick={() => pick(o)}>
              <span>{o.label}</span>
              <b>{formatPrice(o.price)}</b>
            </li>
          ))}
          {!found.length && <li className="pos__suggest-none">Nothing matches.</li>}
        </ul>
      )}
    </div>
  );
}
