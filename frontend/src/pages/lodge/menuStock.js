// Reading the counts /menu sends for items with "Track stock" on. stockQty is
// null when something isn't counted; a dish with sizes carries it per size.

// One row per counted item or size.
export function stockRows(sections) {
  return (sections || []).flatMap((section) =>
    section.items
      .filter((item) => item.trackStock)
      .flatMap((item) =>
        (item.portions.length ? item.portions : [null]).map((portion) => ({
          key: `${item.id}:${portion?.label ?? ''}`,
          itemId: item.id,
          itemName: item.name,
          portionLabel: portion?.label ?? '',
          name: portion ? `${item.name} (${portion.label})` : item.name,
          section: section.name,
          stockQty: (portion ?? item).stockQty ?? 0,
          lowStockQty: (portion ?? item).lowStockQty ?? 0,
        }))
      )
  );
}

export const isLowStock = (row) => row.lowStockQty > 0 && row.stockQty <= row.lowStockQty;

// What a menu card says about a counted item: "12 left", "Sold out", or ''.
export function stockSummary(item) {
  if (!item.trackStock) return '';
  const counts = item.portions.length ? item.portions : [item];
  if (counts.every((c) => !c.stockQty)) return 'Sold out';
  return item.portions.length
    ? item.portions.map((p) => `${p.label}: ${p.stockQty ?? 0}`).join(' · ')
    : `${item.stockQty} left`;
}
