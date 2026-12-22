# Checkin Karo: product reference

Reference for an AI assistant. It describes the product as the code stands on 21 December 2026. If another document in the repo disagrees (README.md in particular is an early spec and is out of date), trust the code.

## 1. What it is

Checkin Karo is multi-tenant hotel and lodge management software made by Vengurla Tech, for small and mid-size Indian properties (lodges, hotels, restaurants, bars, event halls and lawns). It replaces the handwritten register, receipt pad and spreadsheets. Vengurla Tech sells it as a subscription and onboards each property by hand.

- Clients: web app (any browser), Android app, Windows desktop app. iPhone is coming soon (iOS build pipeline exists).
- Guests never log in or install anything. They use public web pages reached by link or QR.
- Currency is rupees, time zone is IST, tax is Indian GST. Some text and receipts support Marathi/Devanagari.

## 2. Users

| Who | What they do |
|---|---|
| Vengurla Tech super-admin | Registers properties, switches add-ons on, edits lodge details (unlisted admin area) |
| Owner | Everything: rates, rooms, staff, money, reports |
| Reception | Bookings, check-in/out, billing, guest register |
| Kitchen | Live order queue, cooking, ready |
| Captain | Takes orders from tables and rooms |
| Accountant | Billing, payments, expenses, events |
| Housekeeping / Laundry | Cleaning board / linen and guest laundry only |
| Guest | Public property page, QR food ordering, shared bill/receipt links, feedback form |

Owners can create custom roles from permissions such as bookings.manage, billing.manage, guests.view, customers.manage, enquiries.manage, rooms.manage, reports.view, staff.manage, food.manage, orders.manage/cook/take, events.manage, assets.manage, expenses.manage, income.manage, housekeeping.manage, laundry.manage, bar.manage/take/bill/report, credit.manage, profitLoss.view.

## 3. Property capabilities

A dashboard section appears only if the property has the capability AND the user has the permission.

- Base flags: has rooms, serves food, food room service, food table service.
- Presets: Lodge (rooms only), Lodge with meals, Restaurant (no rooms).
- Add-ons: events, bar, assets, expenses (also unlocks other income and accounts), housekeeping, laundry, other services, channel manager (online booking sites), AI ID scan.

## 4. Modules

### Rooms and pricing
- Room categories with a base price, rooms with floor, bed size, bathroom type, features (price add or subtract) and photos.
- Switchable extras sold per night (AC, extra bed and similar), seasons (percentage adjustment by date range), a price chart and price simulator.
- Dormitory rooms sold bed by bed, with gender and AC options.
- Check-in modes: 24-hour cycle, night based, fixed cycle, and hybrid. Checkout policy settings.

### Bookings and front desk
- Tape chart (room chart) with drag to move or extend. Double booking is refused.
- Drafts, walk-ins, past-dated bookings (switchable), multi-room bookings, open-ended stays.
- Booking states: BOOKED, CHECKED_IN, CHECKED_OUT, CANCELLED. Per-room check-in and checkout.
- Check-in and checkout alerts, overstay detection and conflicts, late checkout.
- Booking edit history. Room moves with the agreed price kept.
- Guest register: every occupant, ID proof (number and photo), vehicles, address, foreign guest details and Form C.
- AI ID scan (optional, credit based): photographs of Indian ID cards are read by a Claude model to fill in name, ID type, number, phone and address.
- Quotations for rooms, menus and events, saved, shared by link, PDF or WhatsApp.

### Billing and money
- Document types: tax invoice, bill of supply, cash receipt, advance receipt / receipt voucher. Each bill is on a GST or non-GST side.
- Separate numbering series with configurable next number. Issued bills are voided and reissued rather than deleted; editing billed stays is a per-property switch with revision history.
- Payments by cash, UPI, card or a split. Advances, discounts with reason, extra charges, round-off, cancellation charges and refunds. No online payment gateway.
- Food posted to room bills or billed by table, room or counter.
- Credit accounts: put a bill on credit, receive payments, outstanding and ageing.
- A4 bills as PDF, thermal printing (Bluetooth/ESC-POS in the apps), share by link or WhatsApp.

### Restaurant
- Menu categories, items, half/full style portions, veg/non-veg, availability, item stock, Excel menu import, menu card designer.
- Raw-material inventory and recipes.
- Dining tables with QR codes; one property QR/link for room service.
- Orders: PENDING, QUEUED, PREPARING, READY, DELIVERED, CANCELLED. Kitchen queue with sound alert, per-dish delivery, edit and returns.
- Guest room ordering needs the room number and a 4-digit PIN issued at check-in, with lockout after repeated failures. Table orders need no PIN and wait for staff to accept. Guests can edit or cancel their own room orders.
- In development on the web (not yet committed): visual floor plan of tables, "cook next" list for the kitchen, cancelled-dish log with what happened to the food, keyboard quick-add order screen, quick pay screen.

### Bar
- Bar menu with sizes, stock tracked in ml and bottles, low-stock limits, bar orders (drinks plus restaurant food), bar bills with their own tax, add to room, sales and stock reports.

### Events and functions
- Venues with rates (including hourly and block rates) and photos, add-ons, per-plate catering, guaranteed and final head count, rooms required.
- States: DRAFT, CONFIRMED, SETTLED, CANCELLED. Diary and list views, clash prevention, extras, advances and final bill.

### Housekeeping, laundry, services, assets
- Cleaning board for rooms and venues, out-of-order rooms, reported issues and lost property.
- Hotel linen send/receive/loss and guest laundry orders with tags.
- Other services sold per use (pool, gaming and similar), billed to room or separately.
- Asset register with QR tags, categories, depreciation, warranty/AMC coverage, work orders, vendors, retired stock.

### Customers and enquiries
- One customer record per person with stay and event history, spend, tags and birthday.
- Enquiries from the public page: NEW, CONTACTED, CONVERTED, CLOSED. Purged after 30 days.

### Accounts and reports
- Expenses (categories, vendors, recurring, part payments, bill uploads) and other income.
- Ledgers: overview, sales, online-platform sales and payouts, income and expense, manual vouchers, book locking, staff salaries and advances, GST, profit and loss.
- Reports: occupancy, revenue, payments, bookings, events, food, bar, services, laundry, bills, expenses, income, assets, GST, feedback, with analytics and Excel/PDF export.

### Online bookings (channel manager)
- Integration with Aiosell. Availability and rates are pushed out; reservations (book, modify, cancel) arrive by webhook, with periodic reconciliation. Problems are queued as "needs attention". Off per property until Vengurla Tech enables it and the owner maps room categories.

### Guest-facing pages
- Public property page (/hotel/:slug): rooms, rates and free rooms, enquiry and WhatsApp contact. Advertised as 0% commission. It does not confirm bookings or take payment.
- QR order pages, shared bills, receipts and quotations, asset QR page, post-stay feedback.

### Notifications
- Guests: WhatsApp (Meta Cloud API, SMSala as fallback) for booking confirmation, walk-in welcome, reminders, checkout, cancellation, bills, receipts, quotations, event messages, feedback requests and birthdays. Per-property auto/manual switches.
- Staff: in-app alerts and Firebase push notifications.

## 5. Offline behaviour

The Android and Windows apps keep working without internet for the common front-desk path: bookings, check-in, checkout and billing for one ordinary room per booking. Actions are queued and replayed in order when the network returns. The server stays the authority; conflicts and price differences are held for the desk to resolve. Dormitory beds and multi-room bookings need a connection. The web app should not be described as offline-capable.

## 6. What it does not do

- No online payment gateway and no guest login or guest app.
- The property's own public page does not take confirmed bookings.
- No iPhone app yet.

## 7. Technical summary

| Layer | Stack |
|---|---|
| Backend | Node.js 20+, Express 5, Microsoft SQL Server (mssql), Zod validation, JWT with refresh tokens, pino, node-cron, multer and sharp, pdfkit. Plain JavaScript |
| Web | React 19, Vite, React Router, Framer Motion, Leaflet, jsPDF. Plain JavaScript |
| Mobile and desktop | Flutter (Riverpod, Dio, SQLite), Android and Windows |
| Marketing site | Separate Vite landing page served at "/" |
| Hosting | One Node server serves the API, the web app and the landing page; deployed to Windows Plesk/IIS through GitHub Actions |

- Layout: backend/src/modules/&lt;feature&gt; (routes, controller, schema, service), frontend/src/pages, flutter_frontend/lib (screens, view models, use cases, repositories, API).
- Database: one shared database, every business table scoped by lodge_id. backend/src/config/schema.sql builds it from nothing; numbered files in backend/migrations carry existing databases forward. A schema change goes in both.
- The web and Flutter apps use the same API and the same permission and capability rules; a feature added to one usually needs adding to the other.
- Background jobs: WhatsApp reminders and feedback, overstay push, channel manager push and reconciliation, enquiry purge.
- Tests: Node's built-in test runner in backend/tests.
