// The four sidebar sections under Reports & Analytics, and the tabs each holds.
// A section shows only the tabs the property and the login can use, and no tab
// strip at all when just one is left.
export const REPORT_SECTIONS = {
  overview: ['overview', 'revenue', 'payments'],
  sales: ['bookings', 'events', 'food', 'bar', 'services', 'laundry'],
  finance: ['financial', 'bills', 'expenses', 'income'],
  assets: ['assets'],
  // Tax & GST and Profit & Loss have a page of their own under Accounts, so no
  // Reports page lists them (see ACCOUNT_SECTION_OF_TAB).
  gst: ['gst'],
  profitLoss: ['profitLoss'],
};

// The sections that are a row of the Reports & Analytics sidebar group.
export const REPORT_SIDEBAR_SECTIONS = ['overview', 'sales', 'finance', 'assets'];

// Report tabs that open from the Accounts group instead.
export const ACCOUNT_SECTION_OF_TAB = { gst: 'acc-gst', profitLoss: 'acc-pnl' };

export const reportSectionOf = (tab) =>
  REPORT_SIDEBAR_SECTIONS.find((k) => REPORT_SECTIONS[k].includes(tab)) || 'overview';

// The dashboard section (?section=) a report tab lives under.
export const sectionKeyOfTab = (tab) => ACCOUNT_SECTION_OF_TAB[tab] || `report-${reportSectionOf(tab)}`;
