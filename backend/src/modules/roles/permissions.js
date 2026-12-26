// The full set of things a lodge role can be granted. Anything not listed here
// is rejected when saving a role, so a typo can't silently create a permission
// that no route ever checks.
//
// Kept deliberately coarse — one entry per dashboard section — because that's
// the granularity an owner actually reasons about ("can reception touch the
// price chart?"), not per-endpoint CRUD flags they'd have to assemble.
const PERMISSIONS = [
  {
    key: 'bookings.manage',
    label: 'Bookings & tape chart',
    description: 'View the room chart, create bookings, check guests in and out.',
  },
  {
    key: 'billing.manage',
    label: 'Billing & GST',
    description: 'Issue and void bills, record payments.',
  },
  {
    key: 'guests.view',
    label: 'Guest register',
    description: 'Browse past and present guests, and open their ID proofs.',
  },
  {
    key: 'customers.manage',
    label: 'Customer list',
    description: 'View the customer list, open a profile, and add or edit customers by hand.',
    capability: ['hasRooms', 'hasEvents'],
  },
  {
    key: 'enquiries.manage',
    label: 'Enquiries',
    description: 'See enquiries guests send from the public page, follow them up and turn them into bookings.',
    capability: ['hasRooms', 'hasEvents'],
  },
  {
    key: 'rooms.manage',
    label: 'Rooms & rates',
    description: 'Add rooms, categories, seasonal pricing and booking extras. Also lets them change prices or give a concession while booking.',
  },
  {
    key: 'reports.view',
    label: 'Reports & Analytics',
    description:
      'Opens the Reports & Analytics section: room, restaurant, event, tax, profit & loss, expense, income and asset reports (each still shown only if the property has it). On by default for Owner and Accountant.',
  },
  {
    key: 'staff.manage',
    label: 'Staff & roles',
    description: 'Add staff logins and change what each role can reach.',
  },
  {
    key: 'food.manage',
    label: 'Menu & QR codes',
    description: 'Build the food menu, set up dining tables and print the ordering QR codes.',
    capability: 'servesFood',
  },
  {
    key: 'orders.manage',
    label: 'Kitchen queue',
    description: 'View the live order queue and accept guest QR orders.',
    capability: 'servesFood',
  },
  {
    key: 'orders.cook',
    label: 'Cook orders',
    description: 'Start cooking an accepted order, tick off dishes and mark it ready.',
    capability: 'servesFood',
  },
  {
    key: 'orders.take',
    label: 'Take orders',
    description: 'Place new orders from a table, a room or the counter, edit them until billed, and mark them delivered.',
    capability: 'servesFood',
  },
  {
    key: 'events.manage',
    label: 'Events & functions',
    description: 'Take hall and lawn bookings for functions, quote them, and set up venues and add-ons.',
    capability: 'hasEvents',
  },
  {
    key: 'assets.manage',
    label: 'Asset Inventory',
    description: 'Register equipment, track warranty/AMC, and manage maintenance work orders.',
    capability: 'hasAssets',
  },
  {
    key: 'expenses.manage',
    label: 'Expenses',
    description: 'Log and review property expenses, vendors and recurring bills.',
    capability: 'hasExpenses',
  },
  {
    key: 'ledgers.manage',
    label: 'Ledgers & accounts',
    description: 'Open the double-entry ledgers, trial balance and profit & loss, and record vouchers.',
    capability: 'hasLedgers',
  },
  {
    key: 'income.manage',
    label: 'Other Income',
    description: 'Log and review income outside room/food/function billing — interest, scrap sale, rent received, and the like.',
    capability: 'hasExpenses',
  },
  {
    key: 'housekeeping.manage',
    label: 'Housekeeping',
    description: 'The room cleaning board: start and finish rooms, mark a room for cleaning or close it for repair. No access to bills or payments.',
    capability: 'hasHousekeeping',
  },
  {
    key: 'laundry.manage',
    label: 'Laundry',
    description: 'Send hotel linen for washing, receive it back, and take guests’ laundry. No access to bills or payments.',
    capability: 'hasLaundry',
  },
  {
    key: 'bar.manage',
    label: 'Bar menu & stock',
    description: 'Build the bar menu, receive bottles, adjust stock and set low-stock limits.',
    capability: 'hasBar',
  },
  {
    key: 'bar.take',
    label: 'Bar orders',
    description: 'Take bar orders (drinks and restaurant food), see open orders and mark them delivered.',
    capability: 'hasBar',
  },
  {
    key: 'bar.bill',
    label: 'Bar billing',
    description: 'Bill bar orders and take payment.',
    capability: 'hasBar',
  },
  {
    key: 'bar.report',
    label: 'Bar reports',
    description: 'View bar sales and stock reports.',
    capability: 'hasBar',
  },
  {
    key: 'credit.manage',
    label: 'Credit accounts',
    description: 'Open the Credit page, manage credit accounts, and receive payments against bills that were put on credit. Putting a bill on credit only needs Billing.',
  },
  {
    key: 'profitLoss.view',
    label: 'Profit & Loss',
    description: 'View the combined revenue, expense, other-income and depreciation figures behind Profit & Loss.',
    capability: 'hasExpenses',
  },
];

const PERMISSION_KEYS = PERMISSIONS.map((p) => p.key);

// Built-in role keys. These always exist (seeded with lodge_id NULL) and can be
// re-scoped per lodge, but never renamed or deleted.
const SYSTEM_ROLE_KEYS = ['OWNER', 'RECEPTION', 'KITCHEN', 'CAPTAIN', 'ACCOUNTANT', 'HOUSEKEEPING', 'LAUNDRY'];

// What a property has to be for a built-in role to mean anything. A rooms-only
// lodge has no kitchen, so a Kitchen role there is a login that can reach one
// screen the dashboard already hides — worse than useless, because somebody
// will eventually be given it.
//
// The same idea as the `capability` field on FEATURES in the frontend's
// propertyProfile.js, which is what already hides the food sections.
// ACCOUNTANT isn't listed: billing.manage has no capability gate, so that role
// is offered everywhere. This is about the role itself staying on the picker,
// not about every permission it carries: ACCOUNTANT also carries events.manage,
// expenses.manage and income.manage, which *are* gated (hasEvents, hasExpenses)
// at the individual-permission level in PERMISSIONS/permissionsFor below, so a
// property without those add-ons has an Accountant that simply comes without
// them rather than the whole role being hidden over a permission it can't use.
// requirePermission applies the same gate on every request, so a permission a
// property's add-ons don't cover grants nothing even if a role row still holds it.
const SYSTEM_ROLE_CAPABILITY = {
  KITCHEN: 'servesFood',
  CAPTAIN: 'servesFood',
  HOUSEKEEPING: 'hasHousekeeping',
  LAUNDRY: 'hasLaundry',
};

function isValidPermission(key) {
  return PERMISSION_KEYS.includes(key);
}

// A capability gate passes if the property has any one of the keys named —
// 'customers.manage' is offered to a rooms-only lodge, an events-only lodge,
// or both, the same "any one is enough" shape FEATURES uses on the frontend
// (propertyProfile.js's hasCapability). Most permissions still name just one.
function hasAnyCapability(capability, capabilities) {
  if (!capability) return true;
  const keys = Array.isArray(capability) ? capability : [capability];
  return keys.some((key) => Boolean(capabilities?.[key]));
}

// The permissions worth offering a property of this shape. Filtering here
// rather than in the UI means a rooms-only lodge can't be handed 'orders.manage'
// by a crafted request either.
function permissionsFor(capabilities) {
  return PERMISSIONS.filter((p) => hasAnyCapability(p.capability, capabilities));
}

function permissionAvailableFor(key, capabilities) {
  const permission = PERMISSIONS.find((p) => p.key === key);
  return Boolean(permission) && hasAnyCapability(permission.capability, capabilities);
}

function roleAvailableFor(roleKey, capabilities) {
  const needed = SYSTEM_ROLE_CAPABILITY[roleKey];
  return !needed || Boolean(capabilities?.[needed]);
}

module.exports = {
  PERMISSIONS,
  PERMISSION_KEYS,
  SYSTEM_ROLE_KEYS,
  SYSTEM_ROLE_CAPABILITY,
  isValidPermission,
  permissionsFor,
  permissionAvailableFor,
  roleAvailableFor,
};
