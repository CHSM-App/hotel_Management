// What a property *is*, and what that entitles its account to.
//
// The database stores four independent capability bits (has_rooms, serves_food,
// food_room_service, food_table_service) because the combinations are real and
// an enum would grow a value for every pairing. But nobody onboarding a
// customer thinks in bits — they think "this is a lodge" or "this is a
// restaurant". PROPERTY_TYPES is that translation, and it lives here rather
// than in the registration form so the dashboard, the lodge list and the
// onboarding summary all describe a property the same way.

// `noun` / `Noun` let the onboarding form talk about the thing being registered
// in the customer's own words. Asking a restaurateur for their "lodge name" is
// the kind of small wrongness that makes software feel like it wasn't built for
// you — and it's the moment staff are most likely to wonder whether they picked
// the right option.
export const PROPERTY_TYPES = [
  {
    key: 'LODGE',
    label: 'Lodge',
    noun: 'lodge',
    Noun: 'Lodge',
    examples: { name: 'Sagar Kinara Residency', slug: 'sagar-kinara-residency' },
    tagline: 'Rooms only — no kitchen.',
    description:
      'Rooms, rates, bookings and billing. Nothing food-related appears anywhere in their dashboard.',
    flags: { hasRooms: true, servesFood: false, foodRoomService: false, foodTableService: false },
  },
  {
    key: 'LODGE_WITH_FOOD',
    label: 'Lodge with meals',
    noun: 'lodge',
    Noun: 'Lodge',
    examples: { name: 'Sagar Kinara Residency', slug: 'sagar-kinara-residency' },
    tagline: 'Rooms, plus food to order.',
    description:
      'Everything a lodge gets, plus a menu, ordering QR codes and a kitchen queue. Choose below whether guests order to their rooms, at dining tables, or both.',
    flags: { hasRooms: true, servesFood: true, foodRoomService: true, foodTableService: true },
  },
  {
    key: 'RESTAURANT',
    label: 'Restaurant',
    noun: 'restaurant',
    Noun: 'Restaurant',
    examples: { name: 'Malvan Katta', slug: 'malvan-katta' },
    tagline: 'Food only — no rooms to let.',
    description:
      'Menu, dining tables, QR ordering and the kitchen queue. Bookings, the tape chart, rates and the guest register are hidden entirely.',
    flags: { hasRooms: false, servesFood: true, foodRoomService: false, foodTableService: true },
  },
];

// How a lodge that serves meals takes them. Only meaningful for
// LODGE_WITH_FOOD — a restaurant has no rooms to serve, and a plain lodge has
// no food to take orders for.
export const FOOD_SERVICE_STYLES = [
  {
    key: 'BOTH',
    label: 'Rooms and tables',
    description: 'Guests can order to their room, and diners can order at a table.',
    flags: { foodRoomService: true, foodTableService: true },
  },
  {
    key: 'ROOMS',
    label: 'To rooms only',
    description: 'In-room dining. No dining tables are set up.',
    flags: { foodRoomService: true, foodTableService: false },
  },
  {
    key: 'TABLES',
    label: 'At tables only',
    description: 'A dining hall guests come down to. No ordering from rooms.',
    flags: { foodRoomService: false, foodTableService: true },
  },
];

// The dashboard's sections, and the two things that gate each one: a permission
// the signed-in user must hold, and a capability the property must have.
//
// Shared by OwnerDashboard (to build its sidebar) and by the onboarding form
// (to show exactly what the new account will contain). One list means the
// promise made at signup and the product delivered cannot drift apart.
// The live views of public/ledgers.html, one sidebar item each. Add a ledger here as it is built.
const LEDGER_VIEWS = [['sales', 'Sales & revenue', 'trendingUp'], ['customers', 'Guest & customer ledger', 'users'], ['advances', 'Advances (liabilities)', 'wallet'], ['ota', 'OTA & payout ledger', 'layers'], ['staff', 'Staff ledger', 'users'], ['expenses', 'Expense ledger', 'wallet'], ['vendors', 'Purchase & vendor ledger', 'archive'], ['tax', 'Duties & taxes ledger', 'receipt'], ['cash', 'Cash & bank book', 'landmark'], ['tb', 'Trial balance', 'receipt'], ['pl', 'Profit & loss', 'trendingUp']];

export const FEATURES = [
  {
    key: 'bookings',
    title: 'Room Chart',
    description: 'The room chart, check-in and check-out.',
    permission: 'bookings.manage',
    capability: 'hasRooms',
    icon: 'calendar',
    group: 'Rooms',
  },
  {
    key: 'billing',
    title: 'Room billing',
    description: 'Stay bills, advance receipts and payments.',
    permission: 'billing.manage',
    // Stays only. Table and takeaway bills live in Restaurant billing and
    // function bills in Event billing; room-service food rides on the stay bill.
    capability: 'hasRooms',
    icon: 'receipt',
    group: 'Rooms',
  },
  {
    key: 'guests',
    title: 'Guest register',
    description: 'Occupants, ID records and vehicle numbers.',
    permission: 'guests.view',
    capability: 'hasRooms',
    icon: 'users',
    group: 'Rooms',
  },
  {
    key: 'customers',
    title: 'Customer list',
    description: 'One record per guest — contact details, stay and function history, and spend.',
    permission: 'customers.manage',
    // Rooms or events, either is enough — a repeat guest and a wedding
    // organiser are both customers, and a property with only one of the two
    // still has a customer list worth keeping. Its own group ('Customers',
    // not 'Rooms') for the same reason: an events-only property has no Rooms
    // group to borrow, and every other item in Rooms is gated on hasRooms
    // alone.
    capability: ['hasRooms', 'hasEvents'],
    icon: 'idcard',
    group: 'Customers',
  },
  {
    key: 'credit',
    title: 'Credit accounts',
    description: 'Bills left to pay later — who owes what, ageing, and payments received.',
    permission: 'credit.manage',
    icon: 'receipt',
    group: 'Customers',
  },
  {
    key: 'enquiries',
    title: 'Enquiries',
    description: 'Enquiries guests send from your public page — follow up and convert them.',
    permission: 'enquiries.manage',
    capability: ['hasRooms', 'hasEvents'],
    icon: 'idcard',
    group: 'Customers',
  },
  {
    key: 'food',
    title: 'Orders & Billing',
    description: 'Take orders, the live kitchen queue and bar orders, and bill tables, takeaways and bar tabs — Restaurant and Bar in one place.',
    permission: ['orders.manage', 'orders.take', 'billing.manage', 'bar.take', 'bar.bill'],
    // Either side earns the section; the Restaurant | Bar switch inside shows only what the property has.
    capability: ['servesFood', 'hasBar'],
    icon: 'coffee',
    group: 'Restaurant',
  },
  {
    key: 'events',
    title: 'Event Chart',
    description: 'The function diary — drafts, quotes and advances for halls and lawns.',
    permission: 'events.manage',
    // Its own bit rather than a property type: a rooms-only lodge with a
    // lawn and a restaurant with a party hall are both real.
    capability: 'hasEvents',
    icon: 'party',
    group: 'Events',
  },
  {
    key: 'eventBilling',
    title: 'Event billing',
    description: 'Function bills and advance receipts.',
    permission: 'billing.manage',
    capability: 'hasEvents',
    icon: 'ticket',
    group: 'Events',
  },
  {
    key: 'eventRegister',
    title: 'Event register',
    description: 'Every function as a list, filtered by status.',
    permission: 'events.manage',
    capability: 'hasEvents',
    icon: 'clipboardList',
    group: 'Events',
  },
  {
    key: 'eventSetup',
    title: 'Event setup',
    description: 'Venues and add-ons.',
    permission: 'events.manage',
    capability: 'hasEvents',
    icon: 'sliders',
    group: 'Events',
  },
  {
    key: 'rooms',
    title: 'Rooms & rates',
    description: 'Categories, booking extras and the price chart that computes every rate.',
    permission: 'rooms.manage',
    capability: 'hasRooms',
    icon: 'bed',
    group: 'Rooms',
  },
  {
    key: 'housekeeping',
    title: 'Housekeeping',
    description: 'The cleaning board for rooms and event venues: what to clean, what is ready.',
    // Reception and the owner already hold the last two; the Housekeeping role
    // holds housekeeping.manage.
    permission: ['housekeeping.manage', 'bookings.manage', 'rooms.manage'],
    // An add-on, switched on per property. (Needs rooms too, which the admin
    // forms and the server both enforce.)
    capability: 'hasHousekeeping',
    icon: 'sparkles',
    // Its own group, not under Rooms: it looks after event venues too, and a
    // restaurant with a party hall has no Rooms group to put it in.
    group: 'Housekeeping',
  },
  {
    key: 'laundry',
    title: 'Laundry',
    description: 'Hotel laundry (bedsheets and towels sent for washing and received back) and guests’ laundry.',
    // The Laundry role holds only laundry.manage and sees nothing else.
    permission: ['laundry.manage', 'bookings.manage', 'rooms.manage'],
    // Its own add-on, separate from Housekeeping: a property can have either
    // without the other. (Needs rooms too.)
    capability: 'hasLaundry',
    icon: 'droplet',
    group: 'Housekeeping',
  },
  {
    key: 'otherServices',
    title: 'Other services',
    description: 'Private pool, gaming and other services sold per use, billed like food.',
    // Front desk runs the uses; the owner prices them.
    permission: ['rooms.manage', 'bookings.manage', 'billing.manage'],
    // An add-on, switched on per property like events, assets and expenses.
    // (Needs rooms too, which the admin forms and the server both enforce.)
    capability: 'hasOtherServices',
    icon: 'grid',
    group: 'Rooms',
  },
  {
    key: 'menu',
    title: 'Restaurant Setup',
    description: 'The food menu, dining tables, and the QR codes guests scan to order.',
    permission: 'food.manage',
    capability: 'servesFood',
    icon: 'qrcode',
    group: 'Restaurant',
  },
  {
    key: 'barMenu',
    title: 'Bar Setup',
    description: 'The bar menu, stock in ml and bottles, low-stock alerts and bar tax.',
    permission: 'bar.manage',
    capability: 'hasBar',
    icon: 'layers',
    group: 'Restaurant',
  },
  {
    key: 'staff',
    title: 'Staff & roles',
    description: 'Staff logins, and what each role can reach.',
    permission: 'staff.manage',
    icon: 'userCheck',
    group: 'Setup',
  },
  {
    key: 'billNumbering',
    title: 'Bill Numbering',
    description: 'Where the next bill and advance receipt continue from.',
    permission: 'billing.manage',
    icon: 'hash',
    group: 'Setup',
  },
  {
    key: 'whatsappSettings',
    title: 'WhatsApp Messages',
    description: 'Choose which WhatsApp messages send automatically and which you send by hand.',
    // Owner-only on the server too (PATCH /me/settings).
    permission: 'staff.manage',
    icon: 'messageCircle',
    group: 'Setup',
  },
  {
    key: 'assets',
    title: 'Asset Inventory',
    description: 'Register equipment, track warranty/AMC, and log repairs.',
    permission: 'assets.manage',
    // An add-on, same as Events: off until switched on for the property.
    capability: 'hasAssets',
    icon: 'archive',
    group: 'Housekeeping',
  },
  // ── Accounts ─────────────────────────────────────────────────────────────
  // The books: day-wise ledgers over the same bills, payments and expenses the
  // rest of the dashboard records. They reuse the Expenses permission and flag.
  {
    key: 'acc-home',
    title: 'Overview',
    description: 'Today’s and this month’s sales, money in and out, and what is still to collect or pay.',
    permission: 'expenses.manage',
    capability: 'hasExpenses',
    icon: 'landmark',
    group: 'Accounts',
  },
  {
    key: 'acc-sales',
    title: 'Sales',
    description: 'Every bill and manual sale, day by day.',
    permission: 'expenses.manage',
    capability: 'hasExpenses',
    icon: 'receipt',
    group: 'Accounts',
  },
  // Bookings that came through an online platform, what was sold on them and
  // what the platforms still owe.
  {
    key: 'acc-online',
    title: 'Indirect Sales',
    description: 'Bookings from online platforms and what was billed on them.',
    permission: 'expenses.manage',
    icon: 'link',
    group: 'Accounts',
  },
  {
    key: 'expenses',
    title: 'Expenses',
    description: 'Day-by-day expense book with recurring bills, vendors and categories.',
    permission: 'expenses.manage',
    capability: 'hasExpenses',
    icon: 'wallet',
    group: 'Accounts',
  },
  {
    key: 'income',
    title: 'Other Income',
    description: 'Log income outside room/food/function billing — interest, scrap sale, rent received.',
    permission: 'income.manage',
    // Rides on the same add-on toggle as Expenses — a property that logs
    // costs almost certainly wants to log this kind of income too, and a
    // second lodge-level switch just for this would be one more thing to
    // remember to turn on.
    capability: 'hasExpenses',
    icon: 'trendingUp',
    group: 'Accounts',
  },
  {
    key: 'acc-money',
    title: 'Income & Expense',
    description: 'Every payment received or made, with how it was paid.',
    permission: 'expenses.manage',
    capability: 'hasExpenses',
    icon: 'wallet',
    group: 'Accounts',
  },
  {
    key: 'acc-payroll',
    title: 'Staff Salaries',
    description: 'Who is on payroll, each month’s salary sheet and advances.',
    permission: 'expenses.manage',
    capability: 'hasExpenses',
    icon: 'userCheck',
    group: 'Accounts',
  },
  {
    key: 'acc-gst',
    title: 'Tax & GST',
    description: 'GST collected on bills, by section and by day.',
    permission: 'reports.view',
    icon: 'hash',
    group: 'Accounts',
  },
  {
    key: 'acc-pnl',
    title: 'Profit & Loss',
    description: 'Sales, expenses, depreciation and what is left.',
    // Needs both, not either: P&L shows the expense figures expenses.manage gates elsewhere.
    permission: 'profitLoss.view',
    requiresAll: ['expenses.manage'],
    capability: 'hasExpenses',
    icon: 'trendingUp',
    group: 'Accounts',
  },
  ...LEDGER_VIEWS.map(([view, title, icon]) => ({
    key: `ledgers-${view}`,
    title,
    description: 'Double-entry books: every ledger updates from one voucher entry.',
    permission: 'ledgers.manage',
    capability: 'hasLedgers',
    icon,
    group: 'Ledgers & accounts',
  })),
  {
    key: 'report-overview',
    title: 'Overview',
    description: 'The headline numbers and trends for the property.',
    permission: 'reports.view',
    icon: 'barChart',
    group: 'Reports & Analytics',
  },
  {
    key: 'report-sales',
    title: 'Sales reports',
    description: 'Room bookings, restaurant orders and events — whichever this property sells.',
    permission: ['reports.view', 'bar.report'],
    // Any one earns the section; the tabs inside show only what the property has.
    capability: ['hasRooms', 'servesFood', 'hasEvents', 'hasBar'],
    icon: 'pieChart',
    group: 'Reports & Analytics',
  },
  {
    key: 'report-finance',
    title: 'Finance reports',
    description: 'Bills, expenses and other income.',
    permission: 'reports.view',
    icon: 'landmark',
    group: 'Reports & Analytics',
  },
  {
    key: 'report-assets',
    title: 'Assets report',
    description: 'Equipment owned, its value and upkeep.',
    permission: 'reports.view',
    capability: 'hasAssets',
    icon: 'layers',
    group: 'Reports & Analytics',
  },
];

export const SIDEBAR_GROUP_ORDER = ['Rooms', 'Restaurant', 'Events', 'Housekeeping', 'Customers', 'Accounts', 'Ledgers & accounts', 'Reports & Analytics', 'Setup'];

// The 'Restaurant' group is shown under the name of what the property really has:
// Restaurant, Bar, or Restaurant & Bar. Only the heading changes; keys stay put.
export function sidebarGroupLabel(group, capabilities) {
  if (group === 'Accounts') return 'Accounting ledgers';
  if (group === 'Housekeeping') return 'Housekeeping & Assets';
  if (group !== 'Restaurant' || !capabilities) return group;
  if (capabilities.hasBar && capabilities.servesFood) return 'Restaurant & Bar';
  return capabilities.hasBar ? 'Bar' : 'Restaurant';
}

// A section exists for a property if the property has the capability it needs
// — any one of them, when a feature (like Reports) is earned by more than
// one. Features with no `capability` (staff and roles) are universal.
export function featuresForCapabilities(capabilities) {
  return FEATURES.filter((f) => {
    if (!f.capability) return true;
    const keys = Array.isArray(f.capability) ? f.capability : [f.capability];
    return keys.some((key) => Boolean(capabilities[key]));
  });
}

// Reads a set of flags back as a property type, for describing lodges that
// already exist. Falls back to null for a combination no preset covers — an
// owner can switch food service off after signup, and that shouldn't render as
// a wrong label.
export function propertyTypeOf(capabilities) {
  if (!capabilities) return null;
  if (!capabilities.hasRooms) return capabilities.servesFood ? PROPERTY_TYPES[2] : null;
  if (capabilities.servesFood) return PROPERTY_TYPES[1];
  return PROPERTY_TYPES[0];
}
