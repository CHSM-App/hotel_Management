// What to cook now, worked out from the live queue alone (nothing extra is stored):
// each order's starters first, then mains, then dessert, with the same dish on
// different orders added together.

// ponytail: course is guessed from the menu section's name; give sections a course setting if a lodge names them oddly.
export function courseOf(category) {
  const name = String(category || '').toLowerCase();
  if (/dessert|sweet|ice.?cream/.test(name)) return 2;
  if (/starter|soup|snack|appeti[sz]|chaat|beverage|drink|juice|\btea\b|coffee/.test(name)) return 0;
  return 1;
}

const time = (iso) => (iso ? new Date(iso).getTime() : 0);

export function kitchenPlan(orders, now, lateMinutes, whereOf) {
  const cook = new Map();
  const later = new Map();
  for (const order of orders) {
    if (order.status !== 'QUEUED' && order.status !== 'PREPARING') continue;
    const unready = order.items.filter((i) => !i.readyAt);
    if (!unready.length) continue;
    const current = Math.min(...unready.map((i) => courseOf(i.category)));
    // Dessert waits until the courses before it have been taken to the table.
    const held = current === 2 && order.items.some((i) => courseOf(i.category) < 2 && !i.deliveredAt);
    for (const item of unready) {
      const course = courseOf(item.category);
      if (held || course !== current) {
        const entry = later.get(item.name) || { name: item.name, qty: 0 };
        entry.qty += item.quantity;
        later.set(item.name, entry);
        continue;
      }
      // A later course starts waiting when the one before it came out, not when the order was placed.
      const since = Math.max(
        time(order.placedAt),
        ...order.items.filter((i) => courseOf(i.category) < course).map((i) => time(i.deliveredAt || i.readyAt))
      );
      const note = (order.note || '').trim();
      const key = `${item.menuItemId ?? item.name}|${item.portionId ?? ''}|${note.toLowerCase()}`;
      const entry = cook.get(key) || { key, name: item.name, note, course, qty: 0, since, lines: [] };
      entry.qty += item.quantity;
      entry.since = Math.min(entry.since, since);
      entry.lines.push({ orderId: order.id, itemId: item.id, status: order.status, where: whereOf(order), qty: item.quantity });
      cook.set(key, entry);
    }
  }
  const now_ = [...cook.values()].map((e) => {
    const minutes = Math.max(0, Math.floor((now - e.since) / 60000));
    return { ...e, minutes, late: minutes >= lateMinutes };
  });
  // Late first, then course, then longest waiting.
  now_.sort((a, b) => b.late - a.late || a.course - b.course || a.since - b.since);
  return { cook: now_, later: [...later.values()] };
}
