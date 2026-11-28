// Typed rows [{label, amount}] -> what is priced and sent: named, positive amounts only.
export function cleanExtras(rows) {
  return rows
    .map((r) => ({ label: r.label.trim(), amount: Number(r.amount) }))
    .filter((r) => r.label && r.amount > 0);
}
