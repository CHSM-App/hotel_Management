const round2 = (v) => Math.round(v * 100) / 100;

// A bar bill in the shape BillDocument draws, so it prints on the restaurant's layout.
// Bar prices include tax: taxable value + the tax lines = the bill total.
// On a tax invoice (bar.service billDocumentType) the food is the GST supply, listed on its own
// with SAC, CGST and SGST; the drinks are listed apart as outside GST.
export function toBarInvoice(bill) {
  const discount = bill.discountAmount || 0;
  const drinkTax = bill.taxAmount || 0;
  const foodTax = bill.foodTaxAmount || 0;
  const payments = bill.payments || [];
  const isTax = bill.documentType === 'TAX_INVOICE';
  const food = isTax ? bill.foodSubtotal : 0;
  // The discount is shared in proportion, worked the way the server works it.
  const foodNet = food > 0 ? round2((food * bill.total) / bill.subtotal) : 0;
  const foodDiscount = round2(food - foodNet);
  const cgst = isTax ? round2(foodTax / 2) : 0;
  return {
    ...bill.lodge,
    // 'FOOD' is the stay-less layout a restaurant bill uses.
    kind: 'FOOD',
    status: bill.status || 'ISSUED',
    documentType: isTax ? 'TAX_INVOICE' : 'CASH_RECEIPT',
    billingSide: isTax ? 'GST' : 'NON_GST',
    invoiceNumber: bill.billNumber,
    createdAt: bill.createdAt,
    guestName: bill.customerName,
    guestPhone: bill.customerPhone,
    tableLabel: bill.tableLabel || 'Bar',
    roomSubtotal: 0,
    foodSubtotal: food,
    foodItems: isTax ? bill.foodItems : [],
    foodTaxable: isTax ? round2(foodNet - foodTax) : 0,
    foodDiscountAmount: foodDiscount,
    foodCgstRatePercent: isTax ? bill.foodTaxPercent / 2 : 0,
    foodSgstRatePercent: isTax ? bill.foodTaxPercent / 2 : 0,
    foodCgstAmount: cgst,
    foodSgstAmount: isTax ? round2(foodTax - cgst) : 0,
    barSubtotal: round2(bill.subtotal - food),
    barItems: [...(bill.items || []), ...(isTax ? [] : bill.foodItems || [])],
    barTaxable: round2(bill.total - foodNet - drinkTax - (isTax ? 0 : foodTax)),
    barHeading: isTax ? 'Liquor / Bar (outside GST)' : undefined,
    // With liquor on a tax invoice the total above the tax lines is not all taxable under GST.
    totalLabel: isTax && round2(bill.subtotal - food) > 0 ? 'TOTAL (excl. taxes)' : undefined,
    barTaxPercent: bill.taxPercent,
    barTaxAmount: drinkTax,
    barFoodTaxPercent: bill.foodTaxPercent,
    barFoodTaxAmount: isTax ? 0 : foodTax,
    discountAmount: discount,
    barDiscountAmount: round2(discount - foodDiscount),
    cgstAmount: 0,
    sgstAmount: 0,
    roundOff: 0,
    totalAmount: bill.total,
    advancePaid: 0,
    paymentLines: payments,
    balancePaymentMethod: payments[0]?.method ?? null,
    balanceReference: payments[0]?.reference ?? null,
    creditAmount: bill.creditAmount || 0,
    creditPartyName: bill.creditParty?.name ?? null,
  };
}
