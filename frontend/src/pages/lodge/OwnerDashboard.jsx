import { lazy, Suspense, useEffect, useRef, useState } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { apiGet, ApiError, API_BASE } from '../../lib/api';
import { useUrlState } from '../../lib/urlState';
import { clearSession, getSession } from '../../lib/auth';
import ConfirmDialog from '../../components/ConfirmDialog';
import { FEATURES, SIDEBAR_GROUP_ORDER, sidebarGroupLabel } from '../../lib/propertyProfile';
const RoomsAndRates = lazy(() => import('./RoomsAndRates'));
const ServicesPanel = lazy(() => import('./ServicesPanel'));
const HousekeepingPanel = lazy(() => import('./HousekeepingPanel'));
const LaundryPanel = lazy(() => import('./LaundryPanel'));
const BarSetup = lazy(() => import('./BarSetup'));
import { useOpenIssues } from './useOpenIssues';
import { useOnlineAttention } from './useOnlineAttention';
import { useCheckoutAlerts } from './useCheckoutAlerts';
import { useCheckinAlerts } from './useCheckinAlerts';
import { useOverstayConflicts } from './useOverstayConflicts';
import OverstayConflictsModal from './OverstayConflictsModal';

import { useWorkOrderAlerts } from './useWorkOrderAlerts';
import { useCoverageAlerts } from './useCoverageAlerts';
import { usePendingOrderAlerts } from './usePendingOrderAlerts';
import { useFoodReadyAlerts } from './useFoodReadyAlerts';
import { useReportsReminder } from './useReportsReminder';
import StaffAlertsBell from '../../components/StaffAlertsBell';
const Bookings = lazy(() => import('./Bookings'));
const Quotations = lazy(() => import('./Quotations'));
const Billing = lazy(() => import('./Billing'));
const GuestRegister = lazy(() => import('./GuestRegister'));
const Customers = lazy(() => import('./Customers'));
const CreditPage = lazy(() => import('./CreditPage'));
const Enquiries = lazy(() => import('./Enquiries'));
import { useEnquiryAlerts } from './useEnquiryAlerts';
const ReportsPanel = lazy(() => import('./ReportsPanel'));
const FoodRegisterPage = lazy(() => import('./FoodRegisterPage'));
const BarRegisterPage = lazy(() => import('./BarRegisterPage'));
const ReportRegisterPage = lazy(() => import('./ReportRegisterPage'));
import ErrorBoundary from '../../components/ErrorBoundary';
import { REPORT_SIDEBAR_SECTIONS, sectionKeyOfTab } from '../../lib/reportSections';
const StaffAndRoles = lazy(() => import('./StaffAndRoles'));
const FoodSetup = lazy(() => import('./FoodSetup'));
const BillNumberingPanel = lazy(() => import('./BillNumberingPanel'));
const WhatsAppSettingsPanel = lazy(() => import('./WhatsAppSettingsPanel'));
const OrdersBilling = lazy(() => import('./OrdersBilling'));
const Events = lazy(() => import('./Events'));
const AssetsPanel = lazy(() => import('./AssetsPanel'));
const ExpensesHub = lazy(() => import('./ExpensesHub'));
const IncomePanel = lazy(() => import('./IncomePanel'));
const AccountsHome = lazy(() => import('./accounts/AccountsHome'));
const LedgerPage = lazy(() => import('./accounts/LedgerPage'));
const OnlineSalesPage = lazy(() => import('./accounts/OnlineSalesPage'));
const PayrollPanel = lazy(() => import('./accounts/PayrollPanel'));
const LedgersFrame = lazy(() => import('./LedgersFrame'));
import ProfileMenu from './ProfileMenu';
import LoginSplash from '../../components/LoginSplash';
import PageLoader from '../../components/PageLoader';
import { setBrandLogo } from '../../lib/brand';
import { copyText } from '../../lib/clipboard';
import '../internal/LodgesDashboard.css';
import './OwnerDashboard.css';

const ICON_PATHS = {
  calendar: (
    <>
      <rect x="3" y="4" width="18" height="18" rx="2" />
      <path d="M16 2v4M8 2v4M3 10h18" />
    </>
  ),
  receipt: (
    <>
      <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" />
      <path d="M14 2v6h6M16 13H8M16 17H8" />
    </>
  ),
  bed: (
    <>
      <path d="M2 4v16" />
      <path d="M2 8h18a2 2 0 0 1 2 2v10" />
      <path d="M2 17h20" />
      <path d="M6 8V6a2 2 0 0 1 2-2h3a2 2 0 0 1 2 2v2" />
    </>
  ),
  users: (
    <>
      <path d="M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2" />
      <circle cx="9" cy="7" r="4" />
      <path d="M23 21v-2a4 4 0 0 0-3-3.87" />
      <path d="M16 3.13a4 4 0 0 1 0 7.75" />
    </>
  ),
  coffee: (
    <>
      <path d="M18 8h1a4 4 0 0 1 0 8h-1" />
      <path d="M2 8h16v9a4 4 0 0 1-4 4H6a4 4 0 0 1-4-4z" />
      <path d="M6 1v3M10 1v3M14 1v3" />
    </>
  ),
  messageCircle: (
    <path d="M21 11.5a8.4 8.4 0 0 1-12.4 7.4L3 21l2.1-5.6A8.4 8.4 0 1 1 21 11.5z" />
  ),
  userCheck: (
    <>
      <path d="M16 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2" />
      <circle cx="8.5" cy="7" r="4" />
      <path d="m17 11 2 2 4-4" />
    </>
  ),
  barChart: (
    <>
      <path d="M18 20V10M12 20V4M6 20v-6" />
    </>
  ),
  help: (
    <>
      <circle cx="12" cy="12" r="10" />
      <path d="M9.1 9a3 3 0 0 1 5.8 1c0 2-3 3-3 3" />
      <path d="M12 17h.01" />
    </>
  ),
  party: (
    <>
      <path d="M5.8 11.3 2 22l10.7-3.8" />
      <path d="M4 3h.01M22 8h.01M15 2h.01M22 20h.01" />
      <path d="M22 2l-2.24.75a2.9 2.9 0 0 0-1.96 3.12c.1.86-.57 1.63-1.45 1.63h-.38c-.86 0-1.6.6-1.76 1.44L14 10" />
      <path d="M9 14.5 5.8 11.3l3.5 3.2Z" />
      <path d="M12.2 7.8 16.2 11.8" />
    </>
  ),
  signout: (
    <>
      <path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4" />
      <path d="m16 17 5-5-5-5" />
      <path d="M21 12H9" />
    </>
  ),
  menu: (
    <>
      <path d="M3 6h18M3 12h18M3 18h18" />
    </>
  ),
  dots: (
    <>
      <circle cx="12" cy="5" r="1.6" fill="currentColor" stroke="none" />
      <circle cx="12" cy="12" r="1.6" fill="currentColor" stroke="none" />
      <circle cx="12" cy="19" r="1.6" fill="currentColor" stroke="none" />
    </>
  ),
  search: (
    <>
      <circle cx="11" cy="11" r="7" />
      <path d="m20 20-3.5-3.5" />
    </>
  ),
  building: (
    <>
      <rect x="4" y="2" width="16" height="20" rx="2" />
      <path d="M9 6h.01M15 6h.01M9 10h.01M15 10h.01M9 14h.01M15 14h.01" />
      <path d="M10 22v-4h4v4" />
    </>
  ),
  wrench: (
    <>
      <path d="M14.7 6.3a4 4 0 0 0-5.4 5.4L2 19l3 3 7.3-7.3a4 4 0 0 0 5.4-5.4l-2.8 2.8-2-2z" />
    </>
  ),
  wallet: (
    <>
      <path d="M21 12V7a2 2 0 0 0-2-2H5a2 2 0 0 0-2 2v10a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-5" />
      <path d="M21 12a2 2 0 0 0-2-2h-3a2 2 0 0 0 0 4h3a2 2 0 0 0 2-2Z" />
      <path d="M3 7h13" />
    </>
  ),
  link: (
    <>
      <path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71" />
      <path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71" />
    </>
  ),
  // Added so every sidebar section gets its own icon — several features used
  // to share one glyph (three "wrench" rows, three "users" rows, and so on),
  // which left the rail looking repetitive rather than naming each section.
  idcard: (
    <>
      <rect x="2" y="5" width="20" height="14" rx="2" />
      <circle cx="9" cy="12" r="2.2" />
      <path d="M6.3 16.3c.5-1.4 1.5-2.1 2.7-2.1s2.2.7 2.7 2.1" />
      <path d="M15 10h5M15 13h5M15 16h3" />
    </>
  ),
  ticket: (
    <>
      <path d="M3 9a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v1a2 2 0 0 0 0 4v1a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-1a2 2 0 0 0 0-4Z" />
      <path d="M10 8v1.2M10 11.4v1.2M10 14.6v1.2M10 17.8v-1.2" />
    </>
  ),
  clipboardList: (
    <>
      <rect x="5" y="4" width="14" height="17" rx="2" />
      <rect x="9" y="2" width="6" height="4" rx="1" />
      <path d="M8 11h8M8 14h8M8 17h5" />
    </>
  ),
  sliders: (
    <>
      <line x1="4" y1="6" x2="20" y2="6" />
      <circle cx="15" cy="6" r="2" />
      <line x1="4" y1="12" x2="20" y2="12" />
      <circle cx="9" cy="12" r="2" />
      <line x1="4" y1="18" x2="20" y2="18" />
      <circle cx="16" cy="18" r="2" />
    </>
  ),
  sparkles: (
    <path d="M12 3v4M12 17v4M3 12h4M17 12h4M5.9 5.9l2.5 2.5M15.6 15.6l2.5 2.5M18.1 5.9l-2.5 2.5M8.4 15.6l-2.5 2.5" />
  ),
  wine: <path d="M8 3h8l-.6 6.2A3.4 3.4 0 0 1 12 12.3a3.4 3.4 0 0 1-3.4-3.1L8 3ZM12 12.3V20M8.5 20h7" />,
  droplet: <path d="M12 2.5s7 7.1 7 12a7 7 0 1 1-14 0c0-4.9 7-12 7-12Z" />,
  grid: (
    <>
      <rect x="3" y="3" width="7" height="7" rx="1.5" />
      <rect x="14" y="3" width="7" height="7" rx="1.5" />
      <rect x="3" y="14" width="7" height="7" rx="1.5" />
      <rect x="14" y="14" width="7" height="7" rx="1.5" />
    </>
  ),
  qrcode: (
    <>
      <rect x="3" y="3" width="7" height="7" rx="1" />
      <rect x="14" y="3" width="7" height="7" rx="1" />
      <rect x="3" y="14" width="7" height="7" rx="1" />
      <path d="M14 14h3v3h-3zM19 17h2v4h-4v-2" />
    </>
  ),
  archive: (
    <>
      <rect x="3" y="4" width="18" height="5" rx="1.5" />
      <path d="M5 9v9a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V9" />
      <path d="M10 13h4" />
    </>
  ),
  trendingUp: (
    <>
      <path d="M3 17l6-6 4 4 7-8" />
      <path d="M15 7h5v5" />
    </>
  ),
  pieChart: (
    <>
      <path d="M12 2a10 10 0 1 0 10 10H12Z" />
      <path d="M12 2a10 10 0 0 1 10 10" />
    </>
  ),
  landmark: (
    <>
      <path d="M3 10 12 4l9 6" />
      <path d="M4 10h16v2H4z" />
      <path d="M5 12v7M9 12v7M15 12v7M19 12v7" />
      <path d="M3 21h18" />
    </>
  ),
  layers: (
    <>
      <path d="m12 2 9 5-9 5-9-5 9-5Z" />
      <path d="m3 12 9 5 9-5" />
      <path d="m3 17 9 5 9-5" />
    </>
  ),
  hash: (
    <>
      <line x1="4" y1="9" x2="20" y2="9" />
      <line x1="4" y1="15" x2="20" y2="15" />
      <line x1="10" y1="3" x2="8" y2="21" />
      <line x1="16" y1="3" x2="14" y2="21" />
    </>
  ),
};

export function Icon({ name, size = 18 }) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.75"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      {ICON_PATHS[name]}
    </svg>
  );
}

// Where a login lands when it signs in. The front desk is the job: the tape
// chart is what reception opens first and what an owner walks over to look at,
// so it's the landing page rather than something one click away. A login that
// can't reach it — a kitchen account, or a restaurant with no rooms — falls
// through to the first section it *can* open.
const LANDING_SECTION = 'bookings';

// FEATURES and SIDEBAR_GROUP_ORDER come from lib/propertyProfile — the same
// list the onboarding form reads to tell a new customer what their account will
// contain. One copy is what stops the promise made at signup and the product
// actually delivered from drifting apart.
//
// Each entry is gated twice: by a permission the signed-in user holds, and by a
// capability the property has. Both are checked — an owner holds every
// permission, but a restaurant still has no tape chart.

export default function OwnerDashboard() {
  const navigate = useNavigate();
  const session = getSession();
  const [me, setMe] = useState(null);
  // The opening splash plays once, right after signing in (Login sets the flag).
  const [splash, setSplash] = useState(() => {
    try {
      return sessionStorage.getItem('hm_splash') === '1';
    } catch {
      return false;
    }
  });
  // Hands the property's logo to the loaders (and remembers it for next time).
  const logoUrl = me?.lodge?.logoUrl;
  useEffect(() => {
    if (me?.lodge) setBrandLogo(logoUrl ? `${API_BASE}${logoUrl}` : null);
  }, [me?.lodge, logoUrl]);
  // A logoUrl that 404s (stale path, file removed outside the app) used to
  // render the browser's own broken-image glyph in the topbar badge — this
  // falls back to the mark icon instead, the same as a lodge with no logo at
  // all. Reset whenever the URL itself changes, so a fixed upload gets a
  // fresh attempt rather than staying stuck on the last failure.
  const [logoFailed, setLogoFailed] = useState(false);
  useEffect(() => {
    setLogoFailed(false);
  }, [logoUrl]);
  const endSplash = () => {
    setSplash(false);
    try {
      sessionStorage.removeItem('hm_splash');
    } catch {
      /* ignore */
    }
  };
  const [error, setError] = useState('');
  // Left null until the user picks a section — /me hasn't answered yet on the
  // first render, so which section is even reachable isn't known here. The
  // landing choice is made below, once the permissions are in.
  // Read-only here: every move that sets the section also has to clear the
  // register's status cut, so both are written together through setSearchParams
  // below rather than through this setter.
  const [rawSection] = useUrlState('section');
  const [rawTab] = useUrlState('tab');
  const [rawPage] = useUrlState('page');
  // The old Restaurant billing link now lands on the Billing tab of the merged section.
  // Old links to the single Reports section land on the matching report.
  // The Restaurant report's two full registers open as pages of their own, under Sales reports.
  const foodRegister = { 'food-orders': 'orders', 'food-items': 'items' }[rawSection];
  const barRegister = { 'bar-orders': 'orders', 'bar-items': 'items' }[rawSection];
  // Room bookings, events, other services and laundry share one generic sheet page.
  const otherRegister = /^(bookings|events|services|laundry)-(orders|items)$/.exec(rawSection || '');
  const activeSection =
    foodRegister || barRegister || otherRegister ? 'report-sales' : rawSection === 'restaurantBilling' || rawSection === 'bar' ? 'food' : rawSection === 'reports'
        ? sectionKeyOfTab(rawTab || 'overview')
        : /^report-/.test(rawSection || '') && !REPORT_SIDEBAR_SECTIONS.includes(rawSection.slice(7))
          ? sectionKeyOfTab(rawSection.slice(7))
          : rawSection;
  // Set when a checkout hands a stay to billing, which reads it as it mounts to
  // open that bill straight away. Cleared on any sidebar move, so coming back to
  // billing later lands on the plain queue rather than reopening an old bill.
  const [billNowBookingId, setBillNowBookingId] = useState(null);
  // Bookings the login popup flagged; the room chart rings them until the desk moves on.
  const [attentionIds, setAttentionIds] = useState([]);
  // Set with it when that bill is also the guest's checkout (they are still
  // checked in): { roomId, onDone }. Null for a stay already out.
  const [billNowSettle, setBillNowSettle] = useState(null);
  const billStay = (bookingId, settle) => {
    setBillNowBookingId(bookingId ?? null);
    setBillNowSettle(settle ?? null);
  };
  // The same hand-over for a function: "Settle & bill" on an event opens its
  // bill over the events section rather than sending the desk to billing.
  const [billNowEventId, setBillNowEventId] = useState(null);
  // Bumped when a function's bill modal closes, so the diary behind it
  // re-reads: the bill settles the function, and a tile that stayed red
  // after the paper was printed had the desk refreshing the page to see it.
  const [eventsRefresh, setEventsRefresh] = useState(0);
  // A settled function's bill, opened as the issued document rather than as
  // a bill still to be written.
  const [viewEventInvoiceId, setViewEventInvoiceId] = useState(null);
  // Feedback for the topbar "copy public link" button, mirrored from the same
  // pattern in HotelProfileModal.
  const [linkCopied, setLinkCopied] = useState('');

  // The enquiry behind a "Confirm booking" click in Enquiries.jsx, handed
  // over here and down to Bookings/Events so each can open its new-booking
  // form pre-filled from it rather than blank — same lifted-state shape as
  // billNowBookingId/billNowEventId above. Cleared once that screen has
  // consumed it (onPrefillConsumed), so coming back to Bookings/Events later
  // doesn't reopen the same form a second time.
  const [pendingBookingEnquiry, setPendingBookingEnquiry] = useState(null);
  const [pendingEventEnquiry, setPendingEventEnquiry] = useState(null);
  // The saved quotation behind a "Convert to booking" click on the Quotations
  // page, handed to Bookings the same way.
  const [pendingBookingQuotation, setPendingBookingQuotation] = useState(null);

  // The tape chart's legend following a colour into the register's cut of it.
  //
  // Both keys are written in one go rather than through the two useUrlState
  // setters: each of those replaces the URL from the params it captured on this
  // render, so calling them in sequence would have the second overwrite the
  // first and land on the register with no status chosen.
  const [, setSearchParams] = useSearchParams();
  const showRegisterWithStatus = (status, range) => {
    setBillNowBookingId(null);
    setBillNowEventId(null);
    setSearchParams(
      (prev) => {
        const updated = new URLSearchParams(prev);
        updated.set('section', 'guests');
        updated.delete('page');
        // 'today' opens the register on today alone instead of the month.
        if (range) updated.set('range', range);
        else updated.delete('range');
        // See showSection: a sub-tab belongs to the section that drew it, and
        // the register has none of its own to carry.
        updated.delete('tab');
        if (status) updated.set('status', status);
        else updated.delete('status');
        return updated;
      },
      { replace: true }
    );
  };

  // The bell's "View" on an enquiry alert: straight to the Enquiries section,
  // written in one go with the section for the same reason as above.
  const openFoodToBill = () => {
    setBillNowBookingId(null);
    setBillNowEventId(null);
    setSearchParams(
      (prev) => {
        const updated = new URLSearchParams(prev);
        updated.set('section', 'billing');
        updated.delete('page');
        updated.set('tab', 'tables');
        updated.delete('view');
        updated.delete('status');
        return updated;
      },
      { replace: true }
    );
  };

  // Quotations is a secondary page of the Room Chart, not a sidebar section:
  // ?section=bookings&page=quotations keeps Room Chart highlighted, and Back
  // drops the page. Written through setSearchParams in one go for the same
  // reason as showRegisterWithStatus above.
  const setQuotationsPage = (open) =>
    setSearchParams(
      (prev) => {
        const updated = new URLSearchParams(prev);
        if (open) updated.set('page', 'quotations');
        else updated.delete('page');
        updated.delete('tab');
        return updated;
      },
      { replace: true }
    );

  const openQuotations = () => setQuotationsPage(true);

  const convertQuotation = (quotation) => {
    setPendingBookingQuotation(quotation);
    setQuotationsPage(false);
  };

  const openEnquiries = () => {
    setBillNowBookingId(null);
    setBillNowEventId(null);
    setSearchParams(
      (prev) => {
        const updated = new URLSearchParams(prev);
        updated.set('section', 'enquiries');
        updated.delete('page');
        updated.delete('tab');
        updated.delete('view');
        updated.delete('status');
        return updated;
      },
      { replace: true }
    );
  };

  // "Confirm booking" on a ROOM/EVENT enquiry (Enquiries.jsx): the enquiry
  // itself — already loaded there — is handed over so Bookings/Events can
  // open their new-booking form pre-filled from it, rather than this screen
  // fetching the enquiry again. No draft or server write happens here; the
  // enquiry is only ever linked once the desk actually saves that booking
  // (see bookings.service.js / events.service.js's linkConvertedBooking).
  const confirmEnquiryBooking = (enquiry) => {
    setBillNowBookingId(null);
    setBillNowEventId(null);
    setPendingBookingEnquiry(enquiry);
    setSearchParams(
      (prev) => {
        const updated = new URLSearchParams(prev);
        updated.set('section', 'bookings');
        updated.delete('page');
        updated.delete('tab');
        updated.delete('status');
        return updated;
      },
      { replace: true }
    );
  };

  const confirmEnquiryEvent = (enquiry) => {
    setBillNowBookingId(null);
    setBillNowEventId(null);
    setPendingEventEnquiry(enquiry);
    setSearchParams(
      (prev) => {
        const updated = new URLSearchParams(prev);
        updated.set('section', 'events');
        updated.delete('page');
        updated.delete('tab');
        updated.delete('status');
        return updated;
      },
      { replace: true }
    );
  };

  // The register's draft rows going the other way: a parked form is finished on
  // the tape chart, where the booking form it restores into lives, so "View" on
  // a draft moves the desk there and names the draft for Bookings to open as it
  // mounts. Written with the section in one go, for the same reason as above.
  const openDraftInChart = (draftId) => {
    setBillNowBookingId(null);
    setBillNowEventId(null);
    setSearchParams(
      (prev) => {
        const updated = new URLSearchParams(prev);
        updated.set('section', 'bookings');
        updated.delete('page');
        updated.set('draft', String(draftId));
        updated.delete('status');
        return updated;
      },
      { replace: true }
    );
  };

  // "View Report" inside Expenses/Assets — same one-go section+tab move as
  // openDraftInChart, landing on Reports & Analytics already switched to the
  // matching tab rather than its default Overview.
  const openReportsTab = (tabKey) => {
    setBillNowBookingId(null);
    setBillNowEventId(null);
    setSearchParams(
      (prev) => {
        const updated = new URLSearchParams(prev);
        updated.set('section', sectionKeyOfTab(tabKey));
        updated.delete('page');
        updated.set('tab', tabKey);
        updated.delete('status');
        return updated;
      },
      { replace: true }
    );
  };

  // Moving to another section from inside one, as the sidebar would. The
  // register's summary tiles use it to hand a question to the screen that owns
  // the answer.
  //
  // The register's own cuts are dropped on the way out for the same reason the
  // sidebar drops them: a status or billing filter is a narrowing of the
  // register, and carrying it into a screen that has never heard of it would
  // leave a stale ?status= sitting in the URL to be reapplied the next time the
  // register opens.
  //
  // `tab` goes with them, and for a sharper reason: five sections each keep a
  // sub-tab under that one key, and their names don't overlap. Leaving
  // ?tab=checkout behind on the way from Rooms & rates into Billing landed on a
  // billing screen where no tab matched — every chip unselected and the panel
  // blank. A sub-tab belongs to the section that drew it, so it is dropped at
  // the door and each section opens on its own first tab.
  // `range` ({ from, to }) carries the dates a report was showing into the page
  // its figure opens, so a ledger starts on the same period.
  const showSection = (key, range) => {
    setAttentionIds([]);
    setBillNowBookingId(null);
    setBillNowEventId(null);
    setSearchParams(
      (prev) => {
        const updated = new URLSearchParams(prev);
        updated.set('section', key);
        updated.delete('page');
        updated.delete('tab');
        updated.delete('view');
        updated.delete('status');
        updated.delete('billed');
        updated.delete('sort');
        updated.delete('range');
        updated.delete('rfrom');
        updated.delete('rto');
        if (range?.from && range?.to) {
          updated.set('rfrom', range.from);
          updated.set('rto', range.to);
        }
        return updated;
      },
      { replace: true }
    );
  };

  useEffect(() => {
    let ignore = false;

    apiGet('/me', { token: session?.token })
      .then((data) => {
        if (!ignore) setMe(data);
      })
      .catch((err) => {
        if (!ignore) {
          setError(err instanceof ApiError ? err.message : 'Could not load your lodge.');
        }
      });

    return () => {
      ignore = true;
    };
  }, [session?.token]);

  // Signing out drops the session and everything cached behind it, and a
  // half-written booking with it — worth one question at a shared front desk
  // where the button sits next to the profile menu people open all day.
  const [confirmSignOut, setConfirmSignOut] = useState(false);

  // Topbar state. The rail is open by default because on a desk monitor it is
  // always visible; on a phone the same flag instead decides whether the
  // off-canvas drawer is showing at all.
  const isPhone = () => window.matchMedia('(max-width: 800px)').matches;
  const [navOpen, setNavOpen] = useState(() => !isPhone());
  // Desktop's own toggle: the rail never fully hides above the phone
  // breakpoint, it just narrows to icons-only. Separate from navOpen because
  // the two mean different things — navOpen is "is the drawer on screen at
  // all" (phone), railExpanded is "full labels, or just icons" (desktop).
  const [railExpanded, setRailExpanded] = useState(true);
  const toggleRail = () => {
    if (isPhone()) setNavOpen((open) => !open);
    else setRailExpanded((expanded) => !expanded);
  };

  const handleSignOut = () => {
    clearSession();
    navigate('/login', { replace: true });
  };

  // Driven by what /me says this login can actually reach, not by its role
  // name — that's what lets a lodge-defined role, or a customised built-in,
  // show the right menu without the frontend knowing the role exists. The
  // capability check on top of it is about the property, not the person.
  const permissions = me?.user.permissions || [];
  const hasCapability = (item) => {
    if (!item.capability) return true;
    const keys = Array.isArray(item.capability) ? item.capability : [item.capability];
    return keys.some((key) => Boolean(me?.lodge[key]));
  };
  // Same any-of shape as capability: a feature like Food orders is reachable
  // by more than one permission now (the kitchen's queue, or a captain's
  // orders.take), and holding either is enough to see it.
  const hasPermission = (item) => {
    const keys = Array.isArray(item.permission) ? item.permission : [item.permission];
    return keys.some((key) => permissions.includes(key)) && (item.requiresAll || []).every((key) => permissions.includes(key));
  };
  const visibleFeatures = FEATURES.filter((f) => hasPermission(f) && hasCapability(f) && (!f.setting || Boolean(me?.lodge?.settings?.[f.setting])));
  // Resolved rather than stored, so the landing section is whatever the loaded
  // permissions allow without a second render to correct a wrong first guess.
  const activeFeature =
    visibleFeatures.find((f) => f.key === activeSection) ||
    visibleFeatures.find((f) => f.key === LANDING_SECTION) ||
    visibleFeatures[0];

  // The rail keeps its own scroll position when a section is picked.
  const sidebarScrollRef = useRef(null);

  // Each group is a dropdown. Until you click one, only the group holding the
  // open section is expanded; a click then overrides that for the group.
  const [groupToggle, setGroupToggle] = useState({});
  const groupOpen = (group) => groupToggle[group] ?? group === activeFeature?.group;
  const toggleGroup = (group) => setGroupToggle((t) => ({ ...t, [group]: !groupOpen(group) }));

  const sidebarGroups = SIDEBAR_GROUP_ORDER.map((group) => ({
    group,
    features: visibleFeatures.filter((f) => f.group === group),
  })).filter((g) => g.features.length > 0);

  // Problems housekeeping has reported and nobody has closed: a count on the
  // sidebar, an alert at the desk when a new one comes in, and the full rows
  // for the nav bell's housekeeping section (see useOpenIssues — one poll
  // now feeds both).
  const canSeeHousekeeping = visibleFeatures.some((f) => f.key === 'housekeeping');
  const { count: issueCount, issues: housekeepingIssues } = useOpenIssues(session?.token, canSeeHousekeeping);
  // Online bookings the desk still has to place, or pushes to Aiosell that keep failing.
  // Only for properties Vengurla Tech has switched online bookings on for.
  const canSeeRooms = visibleFeatures.some((f) => f.key === 'rooms') && Boolean(me?.lodge?.settings?.channelManager);
  const { count: onlineCount, pushFailing: onlinePushFailing } = useOnlineAttention(session?.token, canSeeRooms);
  const onlineBadge = onlineCount + (onlinePushFailing ? 1 : 0);

  // Each alert category checks its own permission — a role sees only the
  // sections it can actually act on, not every category bundled behind one
  // gate. Rooms whose check-in or check-out time is due soon or already
  // overdue; open maintenance work orders and assets whose cover is lapsing;
  // table orders the kitchen hasn't accepted; and once a month, a reminder
  // that the reports are ready.
  const canManageBookings = permissions.includes('bookings.manage');
  const canManageAssets = permissions.includes('assets.manage') || permissions.includes('reports.view');
  // Whoever can act on a stray guest order — the kitchen (orders.manage) or
  // the captain who walks it over (orders.take) — should hear about one
  // that's gone stale, not just the kitchen.
  const canManageOrders = permissions.includes('orders.manage') || permissions.includes('orders.take');
  const canViewReports = permissions.includes('reports.view');
  const canViewBarReport = permissions.includes('bar.report') || permissions.includes('bar.manage');
  const canManageEnquiries = permissions.includes('enquiries.manage');

  const checkoutAlerts = useCheckoutAlerts(session?.token, canManageBookings);
  const checkinAlerts = useCheckinAlerts(session?.token, canManageBookings);
  // Asked once per login, after the welcome splash is out of the way.
  const { conflicts: overstayConflicts, dismiss: dismissOverstayConflicts } = useOverstayConflicts(
    session?.token,
    canManageBookings && !splash
  );
  const workOrderAlerts = useWorkOrderAlerts(session?.token, canManageAssets);
  const coverageAlerts = useCoverageAlerts(session?.token, canManageAssets);
  const pendingOrderAlerts = usePendingOrderAlerts(session?.token, canManageOrders);
  const canBill = permissions.includes('billing.manage');
  const foodReadyAlerts = useFoodReadyAlerts(session?.token, canBill && Boolean(me?.lodge?.servesFood));
  const { alerts: enquiryAlerts, refresh: refreshEnquiryAlerts } = useEnquiryAlerts(session?.token, canManageEnquiries);
  const reportsReminder = useReportsReminder(canViewReports);

  const housekeepingAlerts = housekeepingIssues.map((i) => ({
    id: `housekeeping-${i.logId}-${i.kind}`,
    category: 'housekeeping',
    message: `${i.space === 'VENUE' ? i.roomNumber : `Room ${i.roomNumber}`}: ${i.kind === 'FOUND' ? 'Item found' : 'Problem reported'} — ${i.text}`,
    urgent: false,
  }));

  const staffAlerts = [
    ...enquiryAlerts.map((a) => ({ ...a, action: { label: 'View', onSelect: openEnquiries } })),
    ...checkinAlerts,
    ...checkoutAlerts,
    ...pendingOrderAlerts,
    ...foodReadyAlerts.map((a) => ({ ...a, action: { label: 'Bill', onSelect: openFoodToBill } })),
    ...workOrderAlerts,
    ...coverageAlerts,
    ...housekeepingAlerts,
    ...reportsReminder,
  ];
  const canSeeStaffAlerts =
    canManageBookings || canManageAssets || canManageOrders || canBill || canViewReports || canSeeHousekeeping || canManageEnquiries;

  return (
    <div className="dash-shell">
      {splash && <LoginSplash lodge={me?.lodge} onDone={endSplash} />}
      <OverstayConflictsModal
        conflicts={overstayConflicts}
        onDismiss={dismissOverstayConflicts}
        onOpenChart={() => {
          dismissOverstayConflicts();
          showSection('bookings');
          setAttentionIds(overstayConflicts.flatMap((c) => [c.bookingId, c.nextBookingId]));
        }}
      />
      {confirmSignOut && (
        <ConfirmDialog
          title="Sign out?"
          message="You will need your phone or email and password to get back in."
          confirmLabel="Sign out"
          cancelLabel="Stay signed in"
          danger
          onConfirm={handleSignOut}
          onCancel={() => setConfirmSignOut(false)}
        />
      )}
      <div className="dash-topbar dash-topbar--light">
        {/* The brand block sits over the rail rather than in the bar's flow:
            it is the sidebar's header, and lining it up with the rail below is
            what stops the bar reading as one undivided strip. */}
        {/* One toggle, both breakpoints: on a phone it shows/hides the
            off-canvas drawer, on a desk monitor it narrows the rail to
            icons-only instead of hiding it (the rail is always-on real
            estate there). Visible at every width now, rather than only
            appearing below the phone breakpoint — a desk monitor with eight
            sections' worth of permanent nav still benefits from being able
            to reclaim that width. */}
        <button
          type="button"
          className="dash-topbar__menu"
          title={navOpen && railExpanded ? 'Collapse sidebar' : 'Expand sidebar'}
          aria-label={navOpen && railExpanded ? 'Collapse sidebar' : 'Expand sidebar'}
          aria-expanded={isPhone() ? navOpen : railExpanded}
          onClick={toggleRail}
        >
          <Icon name="menu" size={20} />
        </button>

        <div className="dash-brand">
          {me?.lodge.logoUrl && !logoFailed ? (
            <span className="dash-brand__badge dash-brand__badge--logo" aria-hidden="true">
              <img
                src={`${API_BASE}${me.lodge.logoUrl}`}
                alt=""
                onError={() => setLogoFailed(true)}
              />
            </span>
          ) : (
            <span className="dash-brand__badge dash-brand__badge--mark" aria-hidden="true">
              {/* A hotel mark, not a generic office building — a crown over a
                  small block with windows and a door reads as "hospitality"
                  at a glance the way the outline building icon didn't.
                  Filled rather than stroked, so it needed its own markup
                  instead of the shared Icon component (which is stroke-only).
                  Blue on the white tile (currentColor, so it follows
                  .dash-brand__badge--mark's own colour), with the windows
                  and door as white cut-outs matching the tile itself. */}
              <svg viewBox="0 0 24 24" width="22" height="22" fill="none">
                <path
                  d="M4.3 9.6 7.4 12.5 9.2 8.3 12 10.6 14.8 8.3 16.6 12.5 19.7 9.6 18.6 16.2H5.4Z"
                  fill="currentColor"
                />
                <circle cx="4.3" cy="8.2" r="1.15" fill="currentColor" />
                <circle cx="12" cy="7.1" r="1.15" fill="currentColor" />
                <circle cx="19.7" cy="8.2" r="1.15" fill="currentColor" />
                <rect x="5.4" y="15.4" width="13.2" height="7.6" rx="1.2" fill="currentColor" />
                <rect x="7.3" y="17.2" width="2.1" height="2.1" rx="0.4" fill="#ffffff" />
                <rect x="14.6" y="17.2" width="2.1" height="2.1" rx="0.4" fill="#ffffff" />
                <rect x="10.7" y="19" width="2.6" height="3" rx="0.5" fill="#ffffff" />
              </svg>
            </span>
          )}
          <span className="dash-brand__text">
            {/* The name is whatever the owner typed, and the block is pinned to
                the rail's width, so a long one clips. title= is what makes the
                clipped half reachable — the full name is also in the profile
                menu, but that is a click away and this is a hover. */}
            <span className="dash-brand__name" title={me?.lodge.name || undefined}>
              {me?.lodge.name || 'Checkin Karo'}
            </span>
            {/* The property's own location rather than a static product
                label — actually distinguishes one hotel from another for an
                owner who manages more than one, instead of repeating
                "Checkin Karo" under every account. Omitted
                entirely rather than shown blank when neither is on file. */}
            {(me?.lodge.city || me?.lodge.state) && (
              <span className="dash-brand__tagline">
                {[me.lodge.city, me.lodge.state].filter(Boolean).join(', ')}
              </span>
            )}
          </span>
        </div>

        {/* No section uses the topbar box anymore (Rooms moved to its own
            inline search) but the gap stays, so the profile chip doesn't
            jump left into where a search box used to sit. */}
        <div className="dash-topbar__search-gap" />

        <div className="dash-topbar__actions">
          {me?.lodge?.slug ? (
            <button
              type="button"
              className="dash-topbar__link-copy"
              title="Copy this hotel's public booking link"
              onClick={async () => {
                const path = me.lodge.hasRooms ? `/hotel/${me.lodge.slug}` : `/order/${me.lodge.slug}`;
                const copied = await copyText(`${window.location.origin}${path}`);
                setLinkCopied(copied ? 'copied' : 'failed');
                setTimeout(() => setLinkCopied(''), 2000);
              }}
            >
              <Icon name="link" size={16} />
              {linkCopied === 'copied' ? 'Copied!' : linkCopied === 'failed' ? 'Press Ctrl+C' : 'Copy public link'}
            </button>
          ) : null}
          {canSeeStaffAlerts && <StaffAlertsBell alerts={staffAlerts} />}
          {me?.user ? (
            <ProfileMenu
              user={me.user}
              lodge={me.lodge}
              onLodgeChange={(lodge) => setMe((m) => ({ ...m, lodge: { ...m.lodge, ...lodge } }))}
              onSignOut={() => setConfirmSignOut(true)}
            />
          ) : (
            // The profile menu is built from /me, so when that call fails there
            // is no menu — and signing out lived only inside it. That left a
            // dashboard nobody could use and nobody could leave, on a machine
            // at a shared front desk, still holding a session. This is the way
            // off it while there is nothing else to show.
            <button
              type="button"
              className="dash-topbar__signout"
              onClick={() => setConfirmSignOut(true)}
            >
              Sign out
            </button>
          )}
        </div>
      </div>

      <div className="dash-body">
        {navOpen && <div className="dash-backdrop" onClick={() => setNavOpen(false)} aria-hidden="true" />}
        <nav
          className={`dash-sidebar${navOpen ? '' : ' dash-sidebar--collapsed'}${railExpanded ? '' : ' dash-sidebar--icon-only'}`}
          aria-label="Dashboard sections"
        >
          {/* Only this region scrolls when the section list runs past the
              viewport — Sign out sits outside it, in its own flex child below,
              so it stays pinned at the floor of the rail instead of scrolling
              out of view with the sections. */}
          <div className="dash-sidebar__scroll" ref={sidebarScrollRef}>
            {sidebarGroups.map(({ group, features }) => (
              <div className="dash-sidebar__group" key={group}>
                <button
                  type="button"
                  className="dash-sidebar__label dash-sidebar__label--toggle"
                  aria-expanded={groupOpen(group)}
                  onClick={() => toggleGroup(group)}
                >
                  {sidebarGroupLabel(group, me?.lodge)}
                  {/* A closed group hides the count on its Housekeeping row, so the
                      heading carries it until the group is opened again. */}
                  {!groupOpen(group) && issueCount > 0 && features.some((f) => f.key === 'housekeeping') && (
                    <span
                      className="dash-sidebar__count dash-sidebar__count--group"
                      aria-label={`${issueCount} open ${issueCount === 1 ? 'issue' : 'issues'}`}
                    >
                      {issueCount}
                    </span>
                  )}
                  <span className="dash-sidebar__chevron" aria-hidden="true">
                    <svg width="12" height="12" viewBox="0 0 12 12" fill="none">
                      <path
                        d="M3 4.5 6 7.5 9 4.5"
                        stroke="currentColor"
                        strokeWidth="1.6"
                        strokeLinecap="round"
                        strokeLinejoin="round"
                      />
                    </svg>
                  </span>
                </button>
                <div
                  className="dash-sidebar__collapse"
                  data-open={groupOpen(group)}
                  // Icon-only mode forces every group open in CSS regardless
                  // of groupOpen's own JS state (see .dash-sidebar--icon-only
                  // in OwnerDashboard.css) — inert has to agree, or a group
                  // the user never explicitly opened would render its icons
                  // visible but unclickable and unfocusable underneath them.
                  inert={!isPhone() && !railExpanded ? undefined : groupOpen(group) ? undefined : ''}
                >
                <ul className="dash-sidebar__list">
                  {features.map((feature) => (
                    <li key={feature.key}>
                      <button
                        type="button"
                        className="dash-sidebar__item"
                        title={feature.title}
                        aria-current={activeFeature?.key === feature.key ? 'page' : undefined}
                        onClick={() => {
                          if (isPhone()) setNavOpen(false);
                          setBillNowBookingId(null);
    setBillNowEventId(null);
                          // Cleared for the same reason billNowBookingId is: the
                          // status cut belongs to the register, and reaching it
                          // from the sidebar means asking for the whole list
                          // rather than resuming a cut the legend made earlier.
                          // The sub-tab goes too — see showSection for why a
                          // ?tab= carried across sections rendered a blank panel.
                          setSearchParams(
                            (prev) => {
                              const updated = new URLSearchParams(prev);
                              updated.set('section', feature.key);
                              updated.delete('page');
                              updated.delete('tab');
                              updated.delete('view');
                              updated.delete('status');
                              return updated;
                            },
                            { replace: true }
                          );
                        }}
                      >
                        <Icon name={feature.icon} />
                        <span className="dash-sidebar__item-label">{feature.title}</span>
                        {feature.soon && <span className="dash-sidebar__soon">Soon</span>}
                        {feature.key === 'rooms' && onlineBadge > 0 && (
                          <span
                            className="dash-sidebar__count"
                            aria-label={onlineCount > 0 ? `${onlineCount} online ${onlineCount === 1 ? 'booking needs' : 'bookings need'} attention` : 'Online prices are not reaching the booking sites'}
                          >
                            {onlineBadge}
                          </span>
                        )}
                        {feature.key === 'housekeeping' && issueCount > 0 && (
                          <span className="dash-sidebar__count" aria-label={`${issueCount} open ${issueCount === 1 ? 'issue' : 'issues'}`}>
                            {issueCount}
                          </span>
                        )}
                      </button>
                    </li>
                  ))}
                </ul>
                </div>
              </div>
            ))}

            {/* Last, and set apart by a rule: every section above is part of the
                property, this is help about all of them. Ungated by permission —
                the guide shows whatever sections the user can actually reach, so
                there is nothing here for a limited role to leak. */}
            <div className="dash-sidebar__group dash-sidebar__guide">
              <ul className="dash-sidebar__list">
                <li>
                  <button
                    type="button"
                    className="dash-sidebar__item"
                    title="User guide"
                    onClick={() => navigate('/guide')}
                  >
                    <Icon name="help" />
                    <span className="dash-sidebar__item-label">User guide</span>
                  </button>
                </li>
              </ul>
            </div>
          </div>

          {/* Signing out lived only behind the topbar avatar, which is the last
              place someone looks for it — every other action on this screen is
              in the sidebar. Pushed to the bottom of the rail and set apart by
              a rule, so it reads as leaving rather than as a ninth section. */}
          <div className="dash-sidebar__footer">
            <button
              type="button"
              className="dash-sidebar__signout"
              title="Sign out"
              onClick={() => setConfirmSignOut(true)}
            >
              <Icon name="signout" size={15} />
              <span className="dash-sidebar__item-label">Sign out</span>
            </button>
          </div>
        </nav>

        {/* The sidebar names the section, so the panel doesn't repeat it as a
            heading. Labelling the landmark keeps that name available to a
            screen reader, which otherwise loses it the moment focus leaves
            the nav. */}
        <main className="dash-main" aria-label={activeFeature?.title}>
          {/* Panels are lazy: each section downloads its code the first time it is opened. */}
          <Suspense fallback={<PageLoader />}>
          {error && (
            <div className="dash-card">
              <div className="dash-state">{error}</div>
            </div>
          )}

          {!error && !me && <PageLoader label="Loading your lodge" />}

          {!error && me && (
            <>
              {activeFeature && activeFeature.key === 'rooms' && (
                <RoomsAndRates showOnline={Boolean(me.lodge.settings?.channelManager)} />
              )}

              {activeFeature && activeFeature.key === 'otherServices' && (
                <ServicesPanel lodge={me.lodge} canBill={canBill} canReadBills={canBill || canViewReports} />
              )}

              {activeFeature && activeFeature.key === 'housekeeping' && <HousekeepingPanel lodge={me.lodge} issueCount={issueCount} />}

              {activeFeature && activeFeature.key === 'laundry' && <LaundryPanel lodge={me.lodge} canBill={canBill} canReadBills={canBill || canViewReports} />}

              {activeFeature && activeFeature.key === 'bookings' && rawPage === 'quotations' && (
                <Quotations onBack={() => setQuotationsPage(false)} onConvert={convertQuotation} permissions={permissions} />
              )}

              {activeFeature && activeFeature.key === 'bookings' && rawPage !== 'quotations' && (
                <Bookings
                  // Opens billing OVER this tab instead of navigating to it.
                  // Checkout used to call setActiveSection('billing'), which
                  // threw reception out of the screen they were working in at
                  // the exact moment a guest was standing at the desk — and
                  // left them to find their way back afterwards.
                  onBillStay={billStay}
                  attentionIds={attentionIds}
                  onShowRegister={showRegisterWithStatus}
                  prefillEnquiry={pendingBookingEnquiry}
                  onPrefillConsumed={() => setPendingBookingEnquiry(null)}
                  onReturnToEnquiries={openEnquiries}
                  prefillQuotation={pendingBookingQuotation}
                  onPrefillQuotationConsumed={() => setPendingBookingQuotation(null)}
                  onOpenQuotations={openQuotations}
                />
              )}

              {activeFeature && activeFeature.key === 'billing' && (
                <Billing lodge={me.lodge} billNowBookingId={billNowBookingId} settle={billNowSettle} />
              )}

              {activeFeature && activeFeature.key === 'eventBilling' && (
                <Billing lodge={me.lodge} stream="event" />
              )}

              {activeFeature && activeFeature.key === 'events' && (
                <Events
                  only="diary"
                  lodge={me.lodge}
                  refreshKey={eventsRefresh}
                  onBillEvent={(eventId) => setBillNowEventId(eventId ?? null)}
                  onViewInvoice={(invoiceId) => setViewEventInvoiceId(invoiceId ?? null)}
                  prefillEnquiry={pendingEventEnquiry}
                  onPrefillConsumed={() => setPendingEventEnquiry(null)}
                  onReturnToEnquiries={openEnquiries}
                />
              )}

              {activeFeature && activeFeature.key === 'eventRegister' && (
                <Events
                  only="list"
                  lodge={me.lodge}
                  refreshKey={eventsRefresh}
                  onBillEvent={(eventId) => setBillNowEventId(eventId ?? null)}
                  onViewInvoice={(invoiceId) => setViewEventInvoiceId(invoiceId ?? null)}
                />
              )}

              {activeFeature && activeFeature.key === 'eventSetup' && (
                <Events
                  only="setup"
                  lodge={me.lodge}
                  refreshKey={eventsRefresh}
                  onBillEvent={(eventId) => setBillNowEventId(eventId ?? null)}
                  onViewInvoice={(invoiceId) => setViewEventInvoiceId(invoiceId ?? null)}
                />
              )}

              {/* A function's bill, opened over the events diary the same way a
                  stay's bill opens over the tape chart. */}
              {billNowEventId != null && (
                <Billing
                  lodge={me.lodge}
                  billNowEventId={billNowEventId}
                  modalOnly
                  onClose={() => {
                    setBillNowEventId(null);
                    setEventsRefresh((k) => k + 1);
                  }}
                />
              )}

              {/* The issued bill of a settled function. Closing it bumps the
                  diary too: a void from inside puts the function back to
                  confirmed, and the tile has to follow. */}
              {viewEventInvoiceId != null && (
                <Billing
                  lodge={me.lodge}
                  viewInvoiceId={viewEventInvoiceId}
                  modalOnly
                  onClose={() => {
                    setViewEventInvoiceId(null);
                    setEventsRefresh((k) => k + 1);
                  }}
                />
              )}

              {/* The bill for a stay, opened over whatever tab asked for it
                  instead of navigating to billing. Just the modal — it is
                  already a full-viewport dialog that closes itself, so putting
                  a panel and a scroll container around it only gave it a
                  stacking context to fight.
                  Not while the billing section is itself open: there the same
                  modal is already reachable from the queue. */}
              {billNowBookingId != null && activeFeature?.key !== 'billing' && (
                <Billing
                  lodge={me.lodge}
                  billNowBookingId={billNowBookingId}
                  settle={billNowSettle}
                  modalOnly
                  onClose={() => setBillNowBookingId(null)}
                />
              )}

              {/* The register's Billed tile leaves for billing, where the
                  invoices it counted actually live — the register can list the
                  stays that were billed, but the bills themselves are another
                  screen's job, and that is the screen the tile is asking for. */}
              {activeFeature && activeFeature.key === 'guests' && (
                <GuestRegister onOpenDraft={openDraftInChart} onBillStay={billStay} onOpenSection={showSection} />
              )}

              {activeFeature && activeFeature.key === 'customers' && <Customers />}

              {activeFeature && activeFeature.key === 'credit' && <CreditPage />}

              {activeFeature && activeFeature.key === 'enquiries' && (
                <Enquiries
                  onChanged={refreshEnquiryAlerts}
                  onConfirmBooking={confirmEnquiryBooking}
                  onConfirmEventBooking={confirmEnquiryEvent}
                />
              )}

              {activeFeature && foodRegister && <ErrorBoundary key={foodRegister}><FoodRegisterPage kind={foodRegister} lodge={me?.lodge} /></ErrorBoundary>}

              {activeFeature && barRegister && <ErrorBoundary key={`bar-${barRegister}`}><BarRegisterPage kind={barRegister} lodge={me?.lodge} /></ErrorBoundary>}

              {activeFeature && otherRegister && <ErrorBoundary key={rawSection}><ReportRegisterPage tab={otherRegister[1]} kind={otherRegister[2]} lodge={me?.lodge} /></ErrorBoundary>}

              {activeFeature && !foodRegister && !barRegister && !otherRegister && activeFeature.key.startsWith('report-') && (
                <ReportsPanel
                  key={activeFeature.key}
                  lodge={me?.lodge}
                  permissions={permissions}
                  only={activeFeature.key.slice('report-'.length)}
                  onOpenSection={showSection}
                />
              )}

              {activeFeature && activeFeature.key === 'staff' && <StaffAndRoles />}

              {activeFeature && activeFeature.key === 'billNumbering' && <BillNumberingPanel />}

              {activeFeature && activeFeature.key === 'whatsappSettings' && (
                <WhatsAppSettingsPanel
                  lodge={me?.lodge}
                  onChange={(settings) => setMe((m) => ({ ...m, lodge: { ...m.lodge, settings: { ...m.lodge.settings, ...settings } } }))}
                />
              )}

              {activeFeature && activeFeature.key === 'food' && (
                <OrdersBilling
                  lodge={me.lodge}
                  permissions={permissions}
                  initialView={rawSection === 'restaurantBilling' ? 'billing' : null}
                  onViewBarReport={canViewBarReport ? () => openReportsTab('bar') : null}
                />
              )}

              {activeFeature && activeFeature.key === 'barMenu' && <BarSetup onViewReport={canViewBarReport ? () => openReportsTab('bar') : null} />}

              {activeFeature && activeFeature.key === 'menu' && (
                <FoodSetup
                  lodge={me.lodge}
                  onLodgeChange={(settings) => setMe((m) => ({ ...m, lodge: { ...m.lodge, ...settings } }))}
                />
              )}

              {activeFeature && activeFeature.key === 'assets' && (
                <AssetsPanel onViewReport={() => openReportsTab('assets')} />
              )}

              {activeFeature && activeFeature.key === 'expenses' && (
                <ExpensesHub onViewReport={() => openReportsTab('expenses')} lodge={me?.lodge} onOpenSection={showSection} onBillStay={billStay} onBillEvent={setBillNowEventId} />
              )}

              {activeFeature && activeFeature.key === 'income' && (
                <IncomePanel onViewReport={() => openReportsTab('income')} />
              )}

              {activeFeature && (activeFeature.key === 'acc-gst' || activeFeature.key === 'acc-pnl') && (
                <ReportsPanel
                  key={activeFeature.key}
                  lodge={me?.lodge}
                  permissions={permissions}
                  only={activeFeature.key === 'acc-gst' ? 'gst' : 'profitLoss'}
                  onOpenSection={showSection}
                />
              )}

              {activeFeature && activeFeature.key.startsWith('ledgers-') && <LedgersFrame view={activeFeature.key.slice(8)} />}

              {activeFeature && activeFeature.key === 'acc-home' && (
                <AccountsHome permissions={permissions} onOpenSection={showSection} />
              )}

              {activeFeature && activeFeature.key === 'acc-sales' && (
                <LedgerPage key="acc-sales" kind="sales" title="Sales" hint="What you sold" lodge={me?.lodge} onOpenSection={showSection} onBillStay={billStay} onBillEvent={setBillNowEventId} />
              )}

              {activeFeature && activeFeature.key === 'acc-online' && <OnlineSalesPage lodge={me?.lodge} canBook={canManageBookings} onBillStay={billStay} />}

              {activeFeature && activeFeature.key === 'acc-payroll' && (
                <PayrollPanel lodge={me?.lodge} permissions={permissions} onOpenSection={showSection} />
              )}

              {activeFeature && activeFeature.key === 'acc-money' && (
                <LedgerPage key="acc-money" kind="money" title="Income & Expense" hint="Every payment" lodge={me?.lodge} onOpenSection={showSection} onBillStay={billStay} onBillEvent={setBillNowEventId} />
              )}

              {activeFeature &&
                !activeFeature.key.startsWith('report-') &&
                !activeFeature.key.startsWith('acc-') &&
                !activeFeature.key.startsWith('ledgers-') &&
                !['rooms', 'otherServices', 'housekeeping', 'laundry', 'bookings', 'billing', 'eventBilling', 'guests', 'customers', 'credit', 'enquiries', 'staff', 'billNumbering', 'whatsappSettings', 'food', 'barMenu', 'menu', 'events', 'eventRegister', 'eventSetup', 'assets', 'expenses', 'income'].includes(
                  activeFeature.key
                ) && (
                  <div className="dash-card">
                    <div className="dash-state">
                      <span className="badge badge--off">Coming soon</span>
                      <p style={{ marginTop: 12 }}>
                        Vengurla Tech is still building this section. Check back soon.
                      </p>
                    </div>
                  </div>
                )}

              {/* Nothing to land on: a role whose permissions have all been
                  taken away, or that only holds permissions for capabilities
                  this property doesn't have. Without this the page would be
                  blank and look broken rather than restricted. */}
              {!activeFeature && (
                <div className="dash-card">
                  <div className="dash-state">
                    Your role doesn&apos;t open any sections yet. Ask the owner to review your
                    permissions under Staff &amp; roles.
                  </div>
                </div>
              )}
            </>
          )}
          </Suspense>
        </main>
      </div>
    </div>
  );
}
