// Fast dish entry. "paneer*2" or "pt*2": a number after * is how many.
export function parseSearch(search) {
  const [text, times] = search.trim().toLowerCase().split('*');
  return { words: text.split(/\s+/).filter(Boolean), qty: Math.min(100, Math.max(1, parseInt(times, 10) || 1)) };
}

// Every word typed must appear in the name, or start the dish's initials ("pt" = Paneer Tikka).
export function matches(words, name) {
  const hay = name.toLowerCase();
  const initials = hay.split(/\s+/).map((w) => w[0]).join('');
  return words.every((w) => hay.includes(w) || initials.startsWith(w));
}
