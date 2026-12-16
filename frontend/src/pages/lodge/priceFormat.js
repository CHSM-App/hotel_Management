export function formatPrice(amount) {
  const n = Number(amount);
  const sign = n < 0 ? '-' : '';
  return `${sign}₹${Math.abs(n).toLocaleString('en-IN', { minimumFractionDigits: 0 })}`;
}

// 'Floor 1' stays 'Floor 1' (some properties already store the word).
export const floorLabel = (f) => (/^floor/i.test(String(f)) ? String(f) : `Floor ${f}`);
