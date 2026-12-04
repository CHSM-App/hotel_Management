import { useEffect, useMemo, useState } from 'react';
import { apiGet, ApiError } from '../../lib/api';
import { useUrlState } from '../../lib/urlState';
import { REPORT_SECTIONS } from '../../lib/reportSections';
import { BillsReport } from './Billing';
import { getSession } from '../../lib/auth';
import { formatPrice } from './priceFormat';
import PageLoader from '../../components/PageLoader';
import BarReports from './BarReports';
import ReportDownloadMenu from '../../components/ReportDownloadMenu';
import ReportPreviewModal from '../../components/ReportPreviewModal';
import {
  BOOKING_STATUS_LABEL,
  DOCUMENT_TYPE_LABEL,
  tendersLabel,
  downloadBookingReportExcel,
  buildBookingReportPdf,
  downloadBookingReportPdf,
  reportPeriodLabel,
  wholeMonthLabel,
} from './bookingReportFile';
import {
  downloadEventsReportExcel,
  buildEventsReportPdf,
  downloadEventsReportPdf,
} from './eventReportFile';
import {
  downloadFoodOrdersReportExcel,
  buildFoodOrdersReportPdf,
  downloadFoodOrdersReportPdf,
} from './foodOrderReportFile';
import { downloadGstReportPdf } from './gstReportFile';
import {
  downloadLaundryReportExcel,
  buildLaundryReportPdf,
  downloadLaundryReportPdf,
  LAUNDRY_ORDER_STATUS_LABEL,
} from './laundryReportFile';
import {
  downloadServicesReportExcel,
  buildServicesReportPdf,
  downloadServicesReportPdf,
} from './servicesReportFile';
import AnalyticsOverview from './AnalyticsOverview';
import RoomsAnalytics from './RoomsAnalytics';
import FunctionsAnalytics from './FunctionsAnalytics';
import FoodAnalytics from './FoodAnalytics';
import ExpensesReportPanel from './ExpensesReportPanel';
import IncomeReportPanel from './IncomeReportPanel';
import AssetsReportPanel from './AssetsReportPanel';
import { BarList } from './AnalyticsCharts';
import '../internal/LodgesDashboard.css';
import './forms.css';
import './ReportsPanel.css';
import './AnalyticsCharts.css';
import SalesBySection from './SalesBySection';
import InsightList from './InsightList';
import FinanceSummaryPanel from './FinanceSummaryPanel';
import { bookingInsights, eventInsights, foodInsights, laundryInsights, profitInsights, serviceInsights } from '../../lib/reportInsights';

const DOCUMENT_LABEL = {
  TAX_INVOICE: 'Tax invoice',
  BILL_OF_SUPPLY: 'Bill of supply',
  CASH_RECEIPT: 'Cash receipt',
};

const STREAM_LABEL = { ROOMS: 'Room', FUNCTIONS: 'Events & functions', FOOD: 'Restaurant', SERVICES: 'Other services', BAR: 'Bar (food GST)' };

const ALL_TABS = [
  { key: 'overview', label: 'Summary' },
  { key: 'revenue', label: 'Revenue' },
  { key: 'payments', label: 'Payments & guests' },
  { key: 'bookings', label: 'Room Bookings', capability: 'hasRooms' },
  { key: 'events', label: 'Events & Functions', capability: 'hasEvents' },
  { key: 'food', label: 'Restaurant', capability: 'servesFood' },
  // The bar's own report (bar_* tables); never mixed into the restaurant tab.
  { key: 'bar', label: 'Bar', capability: 'hasBar', permissionAny: ['bar.report', 'bar.manage'] },
  // Pool, gaming ... sold from the rooms side. Guest laundry bills through here too.
  { key: 'services', label: 'Other services', capability: 'hasOtherServices' },
  // Counts, not sales: linen through the wash, and guest laundry orders.
  { key: 'laundry', label: 'Laundry', capability: 'hasLaundry' },
  // Submitted responses to the "how was your stay" / "how was your event"
  // WhatsApp link — shown for either, since a property can run just one of
  // the two and still have feedback worth seeing.
  { key: 'feedback', label: 'Guest Feedback', capabilityAny: ['hasRooms', 'hasEvents'] },
  // Sales, other income, expenses and profit on one page (profit figures need the P&L permissions).
  { key: 'financial', label: 'Financial report' },
  { key: 'bills', label: 'Bills' },
  { key: 'gst', label: 'Tax & GST' },
  // Needs both permissions, not either — P&L surfaces the same expense
  // figures expenses.manage individually gates elsewhere, so profitLoss.view
  // alone isn't enough to see it.
  { key: 'profitLoss', label: 'Profit & Loss', requiresAll: ['profitLoss.view', 'expenses.manage'], capability: 'hasExpenses' },
  // Same permission + capability gate as OwnerDashboard's own sidebar
  // (propertyProfile.js FEATURES) — expenses/assets are an add-on a property
  // can have switched off entirely, not just a permission a role can lack.
  { key: 'expenses', label: 'Expenses', permission: 'expenses.manage', capability: 'hasExpenses' },
  { key: 'income', label: 'Other Income', permission: 'income.manage', capability: 'hasExpenses' },
  { key: 'assets', label: 'Assets', capability: 'hasAssets' },
];

const EVENT_TYPE_LABEL = {
  BIRTHDAY: 'Birthday',
  WEDDING: 'Wedding',
  RECEPTION: 'Reception',
  ENGAGEMENT: 'Engagement',
  CORPORATE: 'Corporate',
  OTHER: 'Other',
};

const EVENT_STATUS_LABEL = {
  DRAFT: 'Draft',
  CONFIRMED: 'Confirmed',
  SETTLED: 'Settled',
  CANCELLED: 'Cancelled',
};

const ORDER_STATUS_LABEL = {
  PENDING: 'Pending',
  QUEUED: 'Queued',
  PREPARING: 'Preparing',
  READY: 'Ready',
  DELIVERED: 'Delivered',
  CANCELLED: 'Cancelled',
};

const ORDER_SOURCE_LABEL = {
  ROOM: 'Room',
  TABLE: 'Table',
  COUNTER: 'Counter',
};

function todayIso() {
  return new Date(Date.now() + 5.5 * 3600 * 1000).toISOString().slice(0, 10);
}

function startOfMonthIso() {
  return `${todayIso().slice(0, 7)}-01`;
}

function lastDayOfMonth(year, month) {
  // Day 0 of the next month is the last day of this one.
  return new Date(Date.UTC(year, month, 0)).getUTCDate();
}

// For plain YYYY-MM-DD values (report day rows, the date pickers) — forced
// to UTC so the calendar date never shifts a day depending on the viewer's
// local timezone offset.
function formatDateOnly(dateStr) {
  const d = new Date(`${dateStr}T00:00:00Z`);
  return d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' });
}

// Actual arrival/departure clock time. The row already carries the date the
// stay was booked for, so only the time is shown; a stamp that fell on some
// other date (a checkout past midnight) carries its date too, or it would read
// as an impossibly early departure.
function formatClockTime(value, plannedDateIso) {
  const d = new Date(value);
  const time = d.toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit', hour12: true });
  const onDate = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  if (onDate === plannedDateIso) return time;
  return `${formatDateOnly(onDate)}, ${time}`;
}

// For real timestamps (an invoice's issued-at) — has its own timezone
// offset already, so no UTC forcing needed.
function formatTimestamp(value) {
  return new Date(value).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' });
}

const PL_HISTORY_ROWS = [
  { key: 'sales', label: 'Sales', kind: 'money' },
  { key: 'expenses', label: 'Expenses', kind: 'money', value: (c) => c.expenses?.totalExpenses },
  { key: 'operatingProfit', label: 'Operating Profit', kind: 'money', emphasis: true },
  { key: 'totalOtherIncome', label: 'Other Income', kind: 'money' },
  { key: 'interest', label: 'Interest', kind: 'money' },
  { key: 'depreciation', label: 'Depreciation', kind: 'money', value: (c) => c.depreciation?.totalDepreciation },
  { key: 'profitBeforeTax', label: 'Profit before tax', kind: 'money', emphasis: true },
  { key: 'taxPercent', label: 'Tax %', kind: 'percent' },
  { key: 'netProfit', label: 'Net Profit', kind: 'money', emphasis: true },
];

// Sorting a report table by clicking its header. `accessors` maps a column
// key to a function reading the value that column sorts by — not what the
// cell renders, since several columns (guest name + phone, amount + tenders)
// print more than one field in one <td>. Undefined/null sink to the bottom
// regardless of direction, so an empty balance or a not-yet-billed row never
// jumps to the top just because "ascending" treats it as smaller than zero.
function useSortedRows(rows, accessors, initialKey) {
  const [sort, setSort] = useState({ key: initialKey ?? null, dir: 'asc' });

  const sorted = useMemo(() => {
    if (!sort.key || !rows) return rows;
    const getValue = accessors[sort.key];
    if (!getValue) return rows;
    const withIndex = rows.map((row, index) => ({ row, index }));
    withIndex.sort((a, b) => {
      const av = getValue(a.row);
      const bv = getValue(b.row);
      const aEmpty = av == null || av === '';
      const bEmpty = bv == null || bv === '';
      if (aEmpty && bEmpty) return a.index - b.index;
      if (aEmpty) return 1;
      if (bEmpty) return -1;
      let cmp;
      if (typeof av === 'string' || typeof bv === 'string') {
        cmp = String(av).localeCompare(String(bv), undefined, { sensitivity: 'base', numeric: true });
      } else {
        cmp = av < bv ? -1 : av > bv ? 1 : 0;
      }
      if (cmp === 0) cmp = a.index - b.index;
      return sort.dir === 'asc' ? cmp : -cmp;
    });
    return withIndex.map((w) => w.row);
  }, [rows, accessors, sort]);

  const toggle = (key) => {
    setSort((prev) =>
      prev.key === key ? { key, dir: prev.dir === 'asc' ? 'desc' : 'asc' } : { key, dir: 'asc' }
    );
  };

  return [sorted, sort, toggle];
}

// A <th> that sorts its table on click. Plain header cells (nothing worth
// ordering by, like a co-guest breakdown) just render the label as before by
// leaving sortKey unset.
function SortTh({ label, sortKey, sort, onSort, className }) {
  if (!sortKey) return <th className={className}>{label}</th>;
  const active = sort.key === sortKey;
  return (
    <th className={className}>
      <button
        type="button"
        className="reports-panel__sort-th"
        aria-sort={active ? (sort.dir === 'asc' ? 'ascending' : 'descending') : 'none'}
        onClick={() => onSort(sortKey)}
      >
        {label}
        <span className="reports-panel__sort-icon" aria-hidden="true">
          {active ? (sort.dir === 'asc' ? '▲' : '▼') : '⇅'}
        </span>
      </button>
    </th>
  );
}

// `only` names one of those sections; without it the panel keeps all its tabs.
// The three tabs that read the same cross-stream analytics.
const OVERVIEW_TABS = ['overview', 'revenue', 'payments'];

export default function ReportsPanel({ lodge, permissions = [], only = null, onOpenSection }) {
  const session = getSession();
  const token = session?.token;

  // A property only sees the reports its own capabilities can produce — a
  // restaurant with no rooms gets no Bookings tab, a lodge with no function
  // hall gets no Events tab. Same gate OwnerDashboard applies to the sidebar.
  // Expenses/Assets are gated by permission instead, for the same reason.
  const TABS = ALL_TABS.filter(
    (t) =>
      (!only || (REPORT_SECTIONS[only] || []).includes(t.key)) &&
      (!t.capability || Boolean(lodge?.[t.capability])) &&
      (!t.capabilityAny || t.capabilityAny.some((c) => Boolean(lodge?.[c]))) &&
      (!t.permission || permissions.includes(t.permission)) &&
      (!t.permissionAny || t.permissionAny.some((p) => permissions.includes(p))) &&
      // Tabs with no permission of their own ride on reports.view, so a login that
      // only holds bar.report sees the Bar tab and nothing else here.
      (t.permission || t.permissionAny || t.requiresAll || permissions.includes('reports.view')) &&
      (!t.requiresAll || t.requiresAll.every((p) => permissions.includes(p)))
  );
  const [urlTab, setTab] = useUrlState('tab', 'overview');
  const tab = only && REPORT_SECTIONS[only]?.length === 1 ? REPORT_SECTIONS[only][0] : urlTab;
  // A ?tab= this screen doesn't own falls back to the first available tab
  // rather than matching nothing and rendering an empty page under an
  // unselected strip.
  const activeTab = TABS.some((t) => t.key === tab) ? tab : TABS[0]?.key;
  const [barViewHost, setBarViewHost] = useState(null);
  const [barActionsHost, setBarActionsHost] = useState(null);
  const [fromDate, setFromDate] = useState(startOfMonthIso());
  const [toDate, setToDate] = useState(todayIso());
  const validRange = Boolean(fromDate && toDate && toDate >= fromDate);

  // Overview's trend chart comparison — on by default (it's the more useful
  // reading), against the previous period unless the owner asks for the same
  // month a year back.
  const [showComparison, setShowComparison] = useState(true);
  const [compareMode, setCompareMode] = useState('previous_period');

  const [bookings, setBookings] = useState(null);
  const [bookingsError, setBookingsError] = useState('');
  // The Bookings tab is the detailed register — every column shown by
  // default; the toggle exists to hide the tax detail, not reveal it.
  const [showTaxCols, setShowTaxCols] = useState(true);
  // Drives the fetch, not just the download — an owner should see on screen
  // exactly the rows the file will contain.
  const [downloadBusy, setDownloadBusy] = useState('');
  const [downloadError, setDownloadError] = useState('');
  const [occupancy, setOccupancy] = useState(null);
  const [occupancyError, setOccupancyError] = useState('');
  const [gst, setGst] = useState(null);
  const [gstError, setGstError] = useState('');
  const [events, setEvents] = useState(null);
  const [eventsError, setEventsError] = useState('');
  const [foodOrders, setFoodOrders] = useState(null);
  const [foodOrdersError, setFoodOrdersError] = useState('');
  const [servicesReport, setServicesReport] = useState(null);
  const [servicesReportError, setServicesReportError] = useState('');
  const [laundryReport, setLaundryReport] = useState(null);
  const [laundryReportError, setLaundryReportError] = useState('');
  const [feedbackReport, setFeedbackReport] = useState(null);
  const [feedbackReportError, setFeedbackReportError] = useState('');
  const [profitLoss, setProfitLoss] = useState(null);
  const [profitLossError, setProfitLossError] = useState('');
  // The Screener-style multi-year table — full history, not the date-range
  // picker's period, so it's fetched once per tab visit like Expenses/Assets
  // below rather than on every fromDate/toDate change.
  const [plHistory, setPlHistory] = useState(null);
  const [plHistoryError, setPlHistoryError] = useState('');
  const [plGranularity, setPlGranularity] = useState('year');
  // ₹ / Lakh / Crore — a small hotel's figures read better in Lakhs than
  // the reference report's own Crores, so this is a toggle, not a constant.
  const [plUnit, setPlUnit] = useState('actual');

  // Expenses/Assets reports over the full history, not a date range — same
  // endpoints ExpensesPanel/AssetsPanel themselves use, fetched fresh here
  // since a role reaching this tab from Reports rather than from those
  // panels won't already have them in memory.
  const [expensesReportData, setExpensesReportData] = useState(null);
  const [expensesReportError, setExpensesReportError] = useState('');
  const [incomeReportData, setIncomeReportData] = useState(null);
  const [incomeReportError, setIncomeReportError] = useState('');
  const [assetsReportData, setAssetsReportData] = useState(null);
  const [assetsReportError, setAssetsReportError] = useState('');

  // The month picker and the From/To pair drive the same range — this reads
  // the range back as a month so picking "August 2026" keeps showing August
  // rather than blanking the moment the component re-renders.
  const monthValue = wholeMonthLabel(fromDate, toDate) ? fromDate.slice(0, 7) : '';

  const handleMonthChange = (value) => {
    if (!value) return;
    const [year, month] = value.split('-').map(Number);
    setFromDate(`${value}-01`);
    setToDate(`${value}-${String(lastDayOfMonth(year, month)).padStart(2, '0')}`);
  };

  useEffect(() => {
    if (!validRange) return;
    setBookings(null);
    setBookingsError('');
    setDownloadError('');
    apiGet(`/reports/bookings?fromDate=${fromDate}&toDate=${toDate}`, {
      token,
    })
      .then((data) => setBookings(data))
      .catch((err) =>
        setBookingsError(err instanceof ApiError ? err.message : 'Could not load the booking report.')
      );
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [fromDate, toDate]);

  // Fetched once, lazily, the first time each of these tabs is actually
  // opened — not on every panel load, since most sessions reaching Reports
  // never look at either.
  useEffect(() => {
    if (activeTab !== 'expenses' || expensesReportData || expensesReportError) return;
    apiGet('/expenses', { token })
      .then((data) => setExpensesReportData(data.expenses))
      .catch((err) => setExpensesReportError(err instanceof ApiError ? err.message : 'Could not load the expense report.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTab]);

  useEffect(() => {
    if (activeTab !== 'income' || incomeReportData || incomeReportError) return;
    apiGet('/income', { token })
      .then((data) => setIncomeReportData(data.income))
      .catch((err) => setIncomeReportError(err instanceof ApiError ? err.message : 'Could not load the income report.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTab]);

  useEffect(() => {
    if (activeTab !== 'assets' || assetsReportData || assetsReportError) return;
    Promise.all([apiGet('/assets?includeInactive=true', { token }), apiGet('/assets/work-orders', { token })])
      .then(([assetsData, woData]) => setAssetsReportData({ assets: assetsData.assets, workOrders: woData.workOrders }))
      .catch((err) => setAssetsReportError(err instanceof ApiError ? err.message : 'Could not load the asset report.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTab]);

  // The built PDF, held as an object URL so the browser's own viewer can show
  // it. Previewing the real file rather than an HTML lookalike means what is on
  // screen and what gets filed are the same bytes. Cached across opens —
  // closing the modal doesn't throw the built file away, so reopening it
  // doesn't rebuild it; only a fresh Preview on a reloaded report does.
  const [previewUrl, setPreviewUrl] = useState('');
  const [previewBusy, setPreviewBusy] = useState(false);
  const [previewOpen, setPreviewOpen] = useState(false);

  // An object URL pins its blob in memory until it is revoked, so the old one
  // goes whenever it is replaced and when the panel unmounts.
  useEffect(() => () => { if (previewUrl) URL.revokeObjectURL(previewUrl); }, [previewUrl]);

  const handlePreview = async () => {
    if (!bookings) return;
    if (previewUrl) {
      setPreviewOpen(true);
      return;
    }
    setDownloadError('');
    setPreviewBusy(true);
    try {
      setPreviewUrl(URL.createObjectURL(await buildBookingReportPdf(bookings)));
      setPreviewOpen(true);
    } catch {
      setDownloadError('Could not build the PDF preview.');
    } finally {
      setPreviewBusy(false);
    }
  };

  const handleDownload = async (format) => {
    if (!bookings) return;
    setDownloadError('');
    setDownloadBusy(format);
    try {
      if (format === 'excel') {
        await downloadBookingReportExcel(bookings);
      } else {
        await downloadBookingReportPdf(bookings);
      }
    } catch {
      setDownloadError(`Could not build the ${format.toUpperCase()} file.`);
    } finally {
      setDownloadBusy('');
    }
  };

  // Events tab's own preview/download pair — same shape as the booking
  // report's, kept separate since each builds a different document from a
  // different report payload.
  const [eventsDownloadBusy, setEventsDownloadBusy] = useState('');
  const [eventsDownloadError, setEventsDownloadError] = useState('');
  const [eventsPreviewUrl, setEventsPreviewUrl] = useState('');
  const [eventsPreviewBusy, setEventsPreviewBusy] = useState(false);
  const [eventsPreviewOpen, setEventsPreviewOpen] = useState(false);

  useEffect(() => () => { if (eventsPreviewUrl) URL.revokeObjectURL(eventsPreviewUrl); }, [eventsPreviewUrl]);

  const handleEventsPreview = async () => {
    if (!events) return;
    if (eventsPreviewUrl) {
      setEventsPreviewOpen(true);
      return;
    }
    setEventsDownloadError('');
    setEventsPreviewBusy(true);
    try {
      setEventsPreviewUrl(URL.createObjectURL(await buildEventsReportPdf(events)));
      setEventsPreviewOpen(true);
    } catch {
      setEventsDownloadError('Could not build the PDF preview.');
    } finally {
      setEventsPreviewBusy(false);
    }
  };

  const handleEventsDownload = async (format) => {
    if (!events) return;
    setEventsDownloadError('');
    setEventsDownloadBusy(format);
    try {
      if (format === 'excel') {
        await downloadEventsReportExcel(events);
      } else {
        await downloadEventsReportPdf(events);
      }
    } catch {
      setEventsDownloadError(`Could not build the ${format.toUpperCase()} file.`);
    } finally {
      setEventsDownloadBusy('');
    }
  };

  // Food orders tab's own preview/download pair.
  const [foodDownloadBusy, setFoodDownloadBusy] = useState('');
  const [foodDownloadError, setFoodDownloadError] = useState('');
  const [foodPreviewUrl, setFoodPreviewUrl] = useState('');
  const [foodPreviewBusy, setFoodPreviewBusy] = useState(false);
  const [foodPreviewOpen, setFoodPreviewOpen] = useState(false);

  useEffect(() => () => { if (foodPreviewUrl) URL.revokeObjectURL(foodPreviewUrl); }, [foodPreviewUrl]);

  const handleFoodPreview = async () => {
    if (!foodOrders) return;
    if (foodPreviewUrl) {
      setFoodPreviewOpen(true);
      return;
    }
    setFoodDownloadError('');
    setFoodPreviewBusy(true);
    try {
      setFoodPreviewUrl(URL.createObjectURL(await buildFoodOrdersReportPdf(foodOrders)));
      setFoodPreviewOpen(true);
    } catch {
      setFoodDownloadError('Could not build the PDF preview.');
    } finally {
      setFoodPreviewBusy(false);
    }
  };

  const handleFoodDownload = async (format) => {
    if (!foodOrders) return;
    setFoodDownloadError('');
    setFoodDownloadBusy(format);
    try {
      if (format === 'excel') {
        await downloadFoodOrdersReportExcel(foodOrders);
      } else {
        await downloadFoodOrdersReportPdf(foodOrders);
      }
    } catch {
      setFoodDownloadError(`Could not build the ${format.toUpperCase()} file.`);
    } finally {
      setFoodDownloadBusy('');
    }
  };

  // Other services tab's own preview/download pair.
  const [servicesDownloadBusy, setServicesDownloadBusy] = useState('');
  const [servicesDownloadError, setServicesDownloadError] = useState('');
  const [servicesPreviewUrl, setServicesPreviewUrl] = useState('');
  const [servicesPreviewBusy, setServicesPreviewBusy] = useState(false);
  const [servicesPreviewOpen, setServicesPreviewOpen] = useState(false);

  useEffect(() => () => { if (servicesPreviewUrl) URL.revokeObjectURL(servicesPreviewUrl); }, [servicesPreviewUrl]);

  const handleServicesPreview = async () => {
    if (!servicesReport) return;
    if (servicesPreviewUrl) {
      setServicesPreviewOpen(true);
      return;
    }
    setServicesDownloadError('');
    setServicesPreviewBusy(true);
    try {
      setServicesPreviewUrl(URL.createObjectURL(await buildServicesReportPdf(servicesReport)));
      setServicesPreviewOpen(true);
    } catch {
      setServicesDownloadError('Could not build the PDF preview.');
    } finally {
      setServicesPreviewBusy(false);
    }
  };

  const handleServicesDownload = async (format) => {
    if (!servicesReport) return;
    setServicesDownloadError('');
    setServicesDownloadBusy(format);
    try {
      if (format === 'excel') {
        await downloadServicesReportExcel(servicesReport);
      } else {
        await downloadServicesReportPdf(servicesReport);
      }
    } catch {
      setServicesDownloadError(`Could not build the ${format.toUpperCase()} file.`);
    } finally {
      setServicesDownloadBusy('');
    }
  };

  // Laundry tab's own preview/download pair. The guest-laundry section of the
  // PDF/Excel is included only for a property that actually takes guest
  // laundry, same gate the on-screen section itself uses.
  const [laundryDownloadBusy, setLaundryDownloadBusy] = useState('');
  const [laundryDownloadError, setLaundryDownloadError] = useState('');
  const [laundryPreviewUrl, setLaundryPreviewUrl] = useState('');
  const [laundryPreviewBusy, setLaundryPreviewBusy] = useState(false);
  const [laundryPreviewOpen, setLaundryPreviewOpen] = useState(false);

  useEffect(() => () => { if (laundryPreviewUrl) URL.revokeObjectURL(laundryPreviewUrl); }, [laundryPreviewUrl]);

  const handleLaundryPreview = async () => {
    if (!laundryReport) return;
    if (laundryPreviewUrl) {
      setLaundryPreviewOpen(true);
      return;
    }
    setLaundryDownloadError('');
    setLaundryPreviewBusy(true);
    try {
      setLaundryPreviewUrl(
        URL.createObjectURL(
          await buildLaundryReportPdf(laundryReport, { guestLaundry: Boolean(lodge?.hasOtherServices) })
        )
      );
      setLaundryPreviewOpen(true);
    } catch {
      setLaundryDownloadError('Could not build the PDF preview.');
    } finally {
      setLaundryPreviewBusy(false);
    }
  };

  const handleLaundryDownload = async (format) => {
    if (!laundryReport) return;
    setLaundryDownloadError('');
    setLaundryDownloadBusy(format);
    try {
      const guestLaundry = Boolean(lodge?.hasOtherServices);
      if (format === 'excel') {
        await downloadLaundryReportExcel(laundryReport, { guestLaundry });
      } else {
        await downloadLaundryReportPdf(laundryReport, { guestLaundry });
      }
    } catch {
      setLaundryDownloadError(`Could not build the ${format.toUpperCase()} file.`);
    } finally {
      setLaundryDownloadBusy('');
    }
  };

  // GST tab: a straight PDF download, no preview — it is a filing document.
  const [gstDownloadBusy, setGstDownloadBusy] = useState(false);
  const [gstDownloadError, setGstDownloadError] = useState('');
  const handleGstDownload = async () => {
    setGstDownloadError('');
    setGstDownloadBusy(true);
    try {
      await downloadGstReportPdf(gst);
    } catch {
      setGstDownloadError('Could not build the PDF file.');
    } finally {
      setGstDownloadBusy(false);
    }
  };

  useEffect(() => {
    if (!validRange) return;
    setOccupancy(null);
    setOccupancyError('');
    apiGet(`/reports/occupancy?fromDate=${fromDate}&toDate=${toDate}`, { token })
      .then((data) => setOccupancy(data))
      .catch((err) =>
        setOccupancyError(err instanceof ApiError ? err.message : 'Could not load the occupancy report.')
      );
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [fromDate, toDate]);

  useEffect(() => {
    if (!validRange) return;
    setGst(null);
    setGstError('');
    apiGet(`/reports/gst-summary?fromDate=${fromDate}&toDate=${toDate}`, { token })
      .then((data) => setGst(data))
      .catch((err) => setGstError(err instanceof ApiError ? err.message : 'Could not load the GST summary.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [fromDate, toDate]);

  useEffect(() => {
    if (!validRange || activeTab !== 'profitLoss') return;
    setProfitLoss(null);
    setProfitLossError('');
    apiGet(`/reports/profit-loss?fromDate=${fromDate}&toDate=${toDate}`, { token })
      .then((data) => setProfitLoss(data))
      .catch((err) => setProfitLossError(err instanceof ApiError ? err.message : 'Could not load the P&L report.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [fromDate, toDate, activeTab]);

  useEffect(() => {
    if (activeTab !== 'profitLoss') return;
    setPlHistory(null);
    setPlHistoryError('');
    apiGet(`/reports/profit-loss-history?granularity=${plGranularity}`, { token })
      .then((data) => setPlHistory(data))
      .catch((err) => setPlHistoryError(err instanceof ApiError ? err.message : 'Could not load the P&L history.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTab, plGranularity]);

  useEffect(() => {
    if (!validRange || !lodge?.hasEvents) return;
    // Events feed both their own tab and Overview's revenue tile, so they load
    // whenever either is open, not only while the Events tab itself is active.
    if (activeTab !== 'events' && !OVERVIEW_TABS.includes(activeTab)) return;
    setEvents(null);
    setEventsError('');
    apiGet(`/reports/events?fromDate=${fromDate}&toDate=${toDate}`, { token })
      .then((data) => setEvents(data))
      .catch((err) => setEventsError(err instanceof ApiError ? err.message : 'Could not load the events report.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [fromDate, toDate, activeTab]);

  useEffect(() => {
    if (!validRange || !lodge?.servesFood) return;
    if (activeTab !== 'food' && !OVERVIEW_TABS.includes(activeTab)) return;
    setFoodOrders(null);
    setFoodOrdersError('');
    apiGet(`/reports/food-orders?fromDate=${fromDate}&toDate=${toDate}`, { token })
      .then((data) => setFoodOrders(data))
      .catch((err) => setFoodOrdersError(err instanceof ApiError ? err.message : 'Could not load the food orders report.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [fromDate, toDate, activeTab]);

  useEffect(() => {
    if (!validRange || activeTab !== 'services') return;
    setServicesReport(null);
    setServicesReportError('');
    apiGet(`/reports/services?fromDate=${fromDate}&toDate=${toDate}`, { token })
      .then((data) => setServicesReport(data))
      .catch((err) => setServicesReportError(err instanceof ApiError ? err.message : 'Could not load the services report.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [fromDate, toDate, activeTab]);

  useEffect(() => {
    if (!validRange || activeTab !== 'laundry') return;
    setLaundryReport(null);
    setLaundryReportError('');
    apiGet(`/reports/laundry?fromDate=${fromDate}&toDate=${toDate}`, { token })
      .then((data) => setLaundryReport(data))
      .catch((err) => setLaundryReportError(err instanceof ApiError ? err.message : 'Could not load the laundry report.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [fromDate, toDate, activeTab]);

  useEffect(() => {
    if (!validRange || activeTab !== 'feedback') return;
    setFeedbackReport(null);
    setFeedbackReportError('');
    apiGet(`/reports/feedback?fromDate=${fromDate}&toDate=${toDate}`, { token })
      .then((data) => setFeedbackReport(data))
      .catch((err) => setFeedbackReportError(err instanceof ApiError ? err.message : 'Could not load the feedback report.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [fromDate, toDate, activeTab]);

  // Cross-stream analytics (daily trend, revenue mix, functions pipeline,
  // orders-by-hour, top items...) — one fetch shared by Overview, Events and
  // Food, since all three need slices of the same aggregate rather than
  // three narrower ones.
  const [analyticsOverview, setAnalyticsOverview] = useState(null);
  const [analyticsOverviewError, setAnalyticsOverviewError] = useState('');
  useEffect(() => {
    if (!validRange) return;
    if (![...OVERVIEW_TABS, 'events', 'food'].includes(activeTab)) return;
    setAnalyticsOverview(null);
    setAnalyticsOverviewError('');
    apiGet(`/reports/analytics-overview?fromDate=${fromDate}&toDate=${toDate}&compareMode=${compareMode}`, { token })
      .then((data) => setAnalyticsOverview(data))
      .catch((err) => setAnalyticsOverviewError(err instanceof ApiError ? err.message : 'Could not load analytics.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [fromDate, toDate, activeTab, compareMode]);

  const bookingSortAccessors = useMemo(
    () => ({
      invoiceNumber: (b) => b.invoiceNumber,
      guestName: (b) => b.guestName,
      roomNumber: (b) => b.roomNumber,
      checkInDate: (b) => b.checkInDate,
      checkOutDate: (b) => b.checkOutDate,
      nights: (b) => b.nights,
      status: (b) => b.status,
      advanceAmount: (b) => b.advanceAmount,
      discountAmount: (b) => b.discountAmount,
      taxableValue: (b) => b.taxableValue,
      cgstAmount: (b) => b.cgstAmount,
      sgstAmount: (b) => b.sgstAmount,
      roundOff: (b) => b.roundOff,
      billedAmount: (b) => b.billedAmount,
      balanceCollected: (b) => b.balanceCollected,
    }),
    []
  );
  const [sortedBookings, bookingSort, toggleBookingSort] = useSortedRows(
    bookings?.bookings,
    bookingSortAccessors
  );

  const occupancySortAccessors = useMemo(
    () => ({
      date: (d) => d.date,
      occupiedRooms: (d) => d.occupiedRooms,
      occupancyPercent: (d) => d.occupancyPercent,
    }),
    []
  );
  const [sortedOccupancyDays, occupancySort, toggleOccupancySort] = useSortedRows(
    occupancy?.days,
    occupancySortAccessors
  );

  const documentTypeRowObjects = useMemo(
    () => (gst ? Object.entries(gst.byDocumentType).map(([type, t]) => ({ type, ...t })) : []),
    [gst]
  );
  const taxByStreamRows = useMemo(() => {
    if (!gst?.byRevenueStream) return [];
    return Object.entries(gst.byRevenueStream)
      .map(([stream, t]) => ({ label: STREAM_LABEL[stream] || stream, value: t.cgstAmount + t.sgstAmount }))
      .filter((row) => row.value > 0);
  }, [gst]);
  const documentTypeSortAccessors = useMemo(
    () => ({
      type: (r) => DOCUMENT_LABEL[r.type] || r.type,
      count: (r) => r.count,
      taxableValue: (r) => r.taxableValue,
      cgstAmount: (r) => r.cgstAmount,
      sgstAmount: (r) => r.sgstAmount,
      totalAmount: (r) => r.totalAmount,
    }),
    []
  );
  const [sortedDocumentTypeRows, documentTypeSort, toggleDocumentTypeSort] = useSortedRows(
    documentTypeRowObjects,
    documentTypeSortAccessors
  );

  const gstInvoiceSortAccessors = useMemo(
    () => ({
      invoiceNumber: (inv) => inv.invoiceNumber,
      createdAt: (inv) => inv.createdAt,
      guestName: (inv) => inv.guestName,
      documentType: (inv) => DOCUMENT_LABEL[inv.documentType] || inv.documentType,
      cgstAmount: (inv) => inv.cgstAmount,
      sgstAmount: (inv) => inv.sgstAmount,
      totalAmount: (inv) => inv.totalAmount,
    }),
    []
  );
  const [sortedGstInvoices, gstInvoiceSort, toggleGstInvoiceSort] = useSortedRows(
    gst?.invoices,
    gstInvoiceSortAccessors
  );

  const eventSortAccessors = useMemo(
    () => ({
      invoiceNumber: (ev) => ev.invoiceNumber,
      title: (ev) => ev.title,
      organiserName: (ev) => ev.organiserName,
      venueName: (ev) => ev.venueName,
      startAt: (ev) => ev.startAt,
      pax: (ev) => ev.finalPax ?? ev.guaranteedPax ?? ev.expectedPax,
      status: (ev) => ev.status,
      advanceAmount: (ev) => ev.advanceAmount,
      totalAmount: (ev) => ev.totalAmount,
      balanceDue: (ev) => ev.balanceDue,
      creditAmount: (ev) => ev.creditAmount || 0,
    }),
    []
  );
  const [sortedEvents, eventSort, toggleEventSort] = useSortedRows(events?.events, eventSortAccessors);

  const foodOrderSortAccessors = useMemo(
    () => ({
      orderNumber: (o) => o.orderNumber,
      placedAt: (o) => o.placedAt,
      source: (o) => o.source,
      guestName: (o) => o.guestName,
      itemCount: (o) => o.itemCount,
      status: (o) => o.status,
      invoiceNumber: (o) => o.invoiceNumber,
      subtotal: (o) => o.subtotal,
    }),
    []
  );
  const [sortedFoodOrders, foodOrderSort, toggleFoodOrderSort] = useSortedRows(
    foodOrders?.orders,
    foodOrderSortAccessors
  );

  const serviceSortAccessors = useMemo(
    () => ({
      serviceName: (s) => s.serviceName,
      uses: (s) => s.uses,
      quantity: (s) => s.quantity,
      value: (s) => s.value,
    }),
    []
  );
  const [sortedServices, serviceSort, toggleServiceSort] = useSortedRows(
    servicesReport?.byService,
    serviceSortAccessors
  );

  const serviceUsageSortAccessors = useMemo(
    () => ({
      startedAt: (u) => u.startedAt,
      serviceName: (u) => u.serviceName,
      guestName: (u) => u.guestName,
      status: (u) => (u.voided ? 'Voided' : u.status),
      invoiceNumber: (u) => u.invoiceNumber || (u.onRoomBill ? 'Room bill' : ''),
      lineTotal: (u) => u.lineTotal,
    }),
    []
  );
  const [sortedServiceUsages, serviceUsageSort, toggleServiceUsageSort] = useSortedRows(
    servicesReport?.usages,
    serviceUsageSortAccessors
  );

  const linenItemSortAccessors = useMemo(
    () => ({
      name: (i) => i.name,
      changed: (i) => i.changed,
      sent: (i) => i.sent,
      received: (i) => i.received,
      lost: (i) => i.lost,
      damaged: (i) => i.damaged,
      owned: (i) => i.owned,
      inWashNow: (i) => i.inWashNow,
    }),
    []
  );
  const [sortedLinenItems, linenItemSort, toggleLinenItemSort] = useSortedRows(
    laundryReport?.linen?.byItem,
    linenItemSortAccessors
  );

  const linenWasherSortAccessors = useMemo(
    () => ({
      washedBy: (w) => w.washedBy,
      sent: (w) => w.sent,
      received: (w) => w.received,
      lost: (w) => w.lost,
      damaged: (w) => w.damaged,
      notBack: (w) => w.notBack,
      charge: (w) => w.charge,
    }),
    []
  );
  const [sortedLinenWashers, linenWasherSort, toggleLinenWasherSort] = useSortedRows(
    laundryReport?.linen?.byWasher,
    linenWasherSortAccessors
  );

  const guestLaundrySortAccessors = useMemo(
    () => ({
      tagNumber: (o) => o.tagNumber,
      guestName: (o) => o.guestName,
      pieces: (o) => o.pieces,
      status: (o) => LAUNDRY_ORDER_STATUS_LABEL[o.status] || o.status,
      receivedAt: (o) => o.receivedAt,
      deliveredAt: (o) => o.deliveredAt,
      total: (o) => o.total,
      profit: (o) => o.profit,
    }),
    []
  );
  const [sortedGuestLaundry, guestLaundrySort, toggleGuestLaundrySort] = useSortedRows(
    laundryReport?.guest?.orders,
    guestLaundrySortAccessors
  );

  return (
    <div className={`reports-panel reports-panel--${activeTab}`}>
      {TABS.length > 1 && (
      <div className="reports-panel__subtabs">
        {TABS.map((t) => (
          <button
            key={t.key}
            type="button"
            className="reports-panel__subtabs-item"
            aria-current={activeTab === t.key ? 'page' : undefined}
            onClick={() => setTab(t.key)}
          >
            {t.label}
          </button>
        ))}
      </div>
      )}

      {/* Expenses/Assets report the full history, not a date range — the
          picker bar and every date-scoped tab below it don't apply. */}
      {activeTab !== 'expenses' && activeTab !== 'income' && activeTab !== 'assets' && activeTab !== 'bills' && (
      <div className="dash-card reports-panel__compact-filters">
        <div className="reports-panel__compact-row">
          <div className="reports-panel__compact-field">
            <span className="reports-panel__compact-label">Period</span>
            <input
              id="reportsMonth"
              type="month"
              value={monthValue}
              onChange={(e) => handleMonthChange(e.target.value)}
            />
          </div>

          {OVERVIEW_TABS.includes(activeTab) && (
            <>
              <div className="reports-panel__compact-divider" />
              <div className="reports-panel__compact-field">
                <span className="reports-panel__compact-label">Compare to</span>
                <select value={compareMode} onChange={(e) => setCompareMode(e.target.value)}>
                  <option value="previous_period">Previous period</option>
                  <option value="previous_year">Same period, last year</option>
                </select>
              </div>
              <label className="reports-panel__compact-toggle">
                <input
                  type="checkbox"
                  checked={showComparison}
                  onChange={(e) => setShowComparison(e.target.checked)}
                />
                Show change vs. previous period
              </label>
            </>
          )}

          {/* The Bar tab draws its Sales | Stock | Bills switch here, in this card. */}
          {activeTab === 'bar' && <div className="reports-panel__compact-divider" />}
          {activeTab === 'bar' && <div ref={setBarViewHost} />}

          <div className="reports-panel__compact-spacer" />

          {activeTab === 'bar' && <div className="reports-panel__compact-actions" ref={setBarActionsHost} />}

          {activeTab === 'bookings' && bookings && (
            <div className="reports-panel__compact-actions">
              <ReportDownloadMenu
                onPreview={handlePreview}
                onExcel={() => handleDownload('excel')}
                onPdf={() => handleDownload('pdf')}
                previewBusy={previewBusy}
                excelBusy={downloadBusy === 'excel'}
                pdfBusy={downloadBusy === 'pdf'}
              />
            </div>
          )}
          {activeTab === 'events' && events && (
            <div className="reports-panel__compact-actions">
              <ReportDownloadMenu
                onPreview={handleEventsPreview}
                onExcel={() => handleEventsDownload('excel')}
                onPdf={() => handleEventsDownload('pdf')}
                previewBusy={eventsPreviewBusy}
                excelBusy={eventsDownloadBusy === 'excel'}
                pdfBusy={eventsDownloadBusy === 'pdf'}
              />
            </div>
          )}
          {activeTab === 'gst' && gst && (
            <div className="reports-panel__compact-actions">
              <button
                type="button"
                className="btn-secondary reports-panel__compact-btn"
                disabled={gstDownloadBusy}
                onClick={handleGstDownload}
                title="GST register by bill date, for your accountant"
              >
                {gstDownloadBusy ? 'Preparing…' : 'PDF'}
              </button>
              {gstDownloadError && <span className="reports-panel__hint">{gstDownloadError}</span>}
            </div>
          )}
          {activeTab === 'food' && foodOrders && (
            <div className="reports-panel__compact-actions">
              <ReportDownloadMenu
                onPreview={handleFoodPreview}
                onExcel={() => handleFoodDownload('excel')}
                onPdf={() => handleFoodDownload('pdf')}
                previewBusy={foodPreviewBusy}
                excelBusy={foodDownloadBusy === 'excel'}
                pdfBusy={foodDownloadBusy === 'pdf'}
              />
            </div>
          )}
          {activeTab === 'services' && servicesReport && (
            <div className="reports-panel__compact-actions">
              <ReportDownloadMenu
                onPreview={handleServicesPreview}
                onExcel={() => handleServicesDownload('excel')}
                onPdf={() => handleServicesDownload('pdf')}
                previewBusy={servicesPreviewBusy}
                excelBusy={servicesDownloadBusy === 'excel'}
                pdfBusy={servicesDownloadBusy === 'pdf'}
              />
            </div>
          )}
          {activeTab === 'laundry' && laundryReport && (
            <div className="reports-panel__compact-actions">
              <ReportDownloadMenu
                onPreview={handleLaundryPreview}
                onExcel={() => handleLaundryDownload('excel')}
                onPdf={() => handleLaundryDownload('pdf')}
                previewBusy={laundryPreviewBusy}
                excelBusy={laundryDownloadBusy === 'excel'}
                pdfBusy={laundryDownloadBusy === 'pdf'}
              />
            </div>
          )}
        </div>

        <details className="reports-panel__compact-custom">
          <summary>Custom range</summary>
          <div className="field-row field-row--triple">
            <div className="field">
              <label htmlFor="reportsFromDate">From</label>
              <input
                id="reportsFromDate"
                type="date"
                value={fromDate}
                onChange={(e) => setFromDate(e.target.value)}
              />
            </div>
            <div className="field">
              <label htmlFor="reportsToDate">To</label>
              <input
                id="reportsToDate"
                type="date"
                value={toDate}
                min={fromDate || undefined}
                onChange={(e) => setToDate(e.target.value)}
              />
            </div>
          </div>
        </details>

        {!validRange ? (
          <p className="reports-panel__hint">Choose a valid date range.</p>
        ) : (
          <p className="reports-panel__hint">
            Showing <strong>{reportPeriodLabel(fromDate, toDate)}</strong>.
          </p>
        )}
      </div>
      )}

      {activeTab === 'expenses' && (
        expensesReportData ? (
          <ExpensesReportPanel expenses={expensesReportData} onClose={null} />
        ) : expensesReportError ? (
          <p className="reports-panel__hint">{expensesReportError}</p>
        ) : (
          <PageLoader inline label="Loading" />
        )
      )}

      {activeTab === 'income' && (
        incomeReportData ? (
          <IncomeReportPanel income={incomeReportData} onClose={null} />
        ) : incomeReportError ? (
          <p className="reports-panel__hint">{incomeReportError}</p>
        ) : (
          <PageLoader inline label="Loading" />
        )
      )}

      {activeTab === 'assets' && (
        assetsReportData ? (
          <AssetsReportPanel assets={assetsReportData.assets} workOrders={assetsReportData.workOrders} onClose={null} />
        ) : assetsReportError ? (
          <p className="reports-panel__hint">{assetsReportError}</p>
        ) : (
          <PageLoader inline label="Loading" />
        )
      )}

      {activeTab === 'bookings' && (
        <>
          <InsightList items={bookingInsights(bookings, occupancy)} />
          {bookingsError && (
            <div className="dash-card">
              <div className="dash-state">{bookingsError}</div>
            </div>
          )}
          {!bookingsError && validRange && !bookings && (
            <div className="dash-card">
              <PageLoader inline label="Loading" />
            </div>
          )}
          {!bookingsError && bookings && (
            <>
              <RoomsAnalytics fromDate={fromDate} toDate={toDate} validRange={validRange} bookings={bookings} />

              {/* Two bases, same split the PDF/Excel export prints as Part 1
                  and Part 2 — one card grid mixing them read as a single
                  total that should foot, when it never was one. Labelling
                  each half what it actually is stops that expectation before
                  it forms. */}
              <p className="reports-panel__section-label">Stays checking in this period</p>
              <p className="reports-panel__hint">
                Counted by check-in date. Cancelled stays are excluded except for the cancellation charge kept
                on them, which belongs to the money received below instead.
              </p>
              <div className="reports-panel__stat-grid">
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Bookings</span>
                  <span className="reports-panel__stat-value">{bookings.summary.totalBookings}</span>
                </div>
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Checked out</span>
                  <span className="reports-panel__stat-value">
                    {bookings.summary.byStatus.CHECKED_OUT || 0}
                  </span>
                </div>
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Cancelled</span>
                  <span className="reports-panel__stat-value">
                    {bookings.summary.byStatus.CANCELLED || 0}
                  </span>
                </div>
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Room nights</span>
                  <span className="reports-panel__stat-value">{bookings.summary.roomNights}</span>
                </div>
                <div className="reports-panel__stat reports-panel__stat--accent">
                  <span className="reports-panel__stat-label">Room billed</span>
                  <span className="reports-panel__stat-value">
                    {formatPrice(bookings.summary.billedAmount)}
                  </span>
                </div>
              </div>

              <p className="reports-panel__section-label">Money received this period</p>
              <p className="reports-panel__hint">
                Cash basis — dated by when the money moved, whichever stay it was for. Advances + final payments +
                cancellation fees − refunds + credit recovered = total received. Not expected to match the figures above.
              </p>
              <div className="reports-panel__stat-grid">
                <div className="reports-panel__stat reports-panel__stat--positive">
                  <span className="reports-panel__stat-label">Advances received</span>
                  <span className="reports-panel__stat-value">
                    {formatPrice(bookings.summary.collections.advanceCollected)}
                  </span>
                </div>
                {/* The other half of what foots to the total below — same
                    figure the PDF/Excel export prints as "Final payments
                    received", missing here before even though the money was
                    always counted into Total collected. */}
                <div className="reports-panel__stat reports-panel__stat--positive">
                  <span className="reports-panel__stat-label">Final payments received</span>
                  <span className="reports-panel__stat-value">
                    {formatPrice(bookings.summary.collections.balanceCollected)}
                  </span>
                </div>
                {/* Only when a cancellation actually kept money — a zero here
                    would just make the grid wider on every quiet month. */}
                {Number(bookings.summary.cancellationChargesCollected) > 0 && (
                  <div className="reports-panel__stat reports-panel__stat--positive">
                    <span className="reports-panel__stat-label">Cancellation fees collected</span>
                    <span className="reports-panel__stat-value">
                      {formatPrice(bookings.summary.cancellationChargesCollected)}
                    </span>
                  </div>
                )}
                {Number(bookings.summary.refundsPaid) > 0 && (
                  <div className="reports-panel__stat reports-panel__stat--warning">
                    <span className="reports-panel__stat-label">Less: refunds paid</span>
                    <span className="reports-panel__stat-value">
                      − {formatPrice(bookings.summary.refundsPaid)}
                    </span>
                  </div>
                )}
                {/* Money that came in this period for bills written earlier on credit. It is cash of
                    this period, so it is part of Total received; credit given is not. */}
                {Number(bookings.summary.creditRecovered) > 0 && (
                  <div className="reports-panel__stat reports-panel__stat--positive">
                    <span className="reports-panel__stat-label">Credit recovered</span>
                    <span className="reports-panel__stat-value">
                      {formatPrice(bookings.summary.creditRecovered)}
                    </span>
                  </div>
                )}
                <div className="reports-panel__stat reports-panel__stat--accent">
                  <span className="reports-panel__stat-label">Total received</span>
                  <span className="reports-panel__stat-value">
                    {formatPrice(bookings.summary.totalCashReceived ?? bookings.summary.collections.totalCollected)}
                  </span>
                </div>
                {Number(bookings.summary.creditGiven) > 0 && (
                  <div className="reports-panel__stat reports-panel__stat--warning">
                    <span className="reports-panel__stat-label">Billed on credit (not received)</span>
                    <span className="reports-panel__stat-value">
                      {formatPrice(bookings.summary.creditGiven)}
                    </span>
                  </div>
                )}
              </div>

              {downloadError && <p className="reports-panel__hint reports-panel__hint--error">{downloadError}</p>}
              {previewOpen && previewUrl && (
                <ReportPreviewModal
                  title="Booking report preview"
                  url={previewUrl}
                  onClose={() => setPreviewOpen(false)}
                />
              )}

              <div className="reports-panel__table-bar">
                <p className="reports-panel__section-label">Booking register</p>
                <label className="reports-panel__tax-toggle">
                  <input
                    type="checkbox"
                    checked={showTaxCols}
                    onChange={(e) => setShowTaxCols(e.target.checked)}
                  />
                  Tax columns
                </label>
              </div>

              {bookings.bookings.length === 0 ? (
                <div className="dash-card">
                  <div className="dash-state">
                    No bookings arrived in this period.
                  </div>
                </div>
              ) : (
                <div className="dash-card">
                  <div className="dash-table-scroll">
                    <table className="dash-table">
                      <thead>
                        <tr>
                          <SortTh label="Bill no." sortKey="invoiceNumber" sort={bookingSort} onSort={toggleBookingSort} />
                          <SortTh label="Guest" sortKey="guestName" sort={bookingSort} onSort={toggleBookingSort} />
                          <SortTh label="Room" sortKey="roomNumber" sort={bookingSort} onSort={toggleBookingSort} />
                          <SortTh label="Check-in" sortKey="checkInDate" sort={bookingSort} onSort={toggleBookingSort} />
                          <SortTh label="Check-out" sortKey="checkOutDate" sort={bookingSort} onSort={toggleBookingSort} />
                          <SortTh label="Nights" sortKey="nights" sort={bookingSort} onSort={toggleBookingSort} />
                          <SortTh label="Status" sortKey="status" sort={bookingSort} onSort={toggleBookingSort} />
                          <SortTh label="Advance" sortKey="advanceAmount" sort={bookingSort} onSort={toggleBookingSort} />
                          {showTaxCols && (
                            <>
                              <SortTh label="Discount" sortKey="discountAmount" sort={bookingSort} onSort={toggleBookingSort} />
                              <SortTh label="Taxable value" sortKey="taxableValue" sort={bookingSort} onSort={toggleBookingSort} />
                              <SortTh label="CGST" sortKey="cgstAmount" sort={bookingSort} onSort={toggleBookingSort} />
                              <SortTh label="SGST" sortKey="sgstAmount" sort={bookingSort} onSort={toggleBookingSort} />
                              <SortTh label="Round off" sortKey="roundOff" sort={bookingSort} onSort={toggleBookingSort} />
                            </>
                          )}
                          <SortTh label="Room billed" sortKey="billedAmount" sort={bookingSort} onSort={toggleBookingSort} />
                          <SortTh label="Balance" sortKey="balanceCollected" sort={bookingSort} onSort={toggleBookingSort} />
                        </tr>
                      </thead>
                      <tbody>
                        {sortedBookings.map((b) => (
                          <tr key={b.id}>
                            <td>{b.invoiceNumber || '—'}</td>
                            <td>
                              {b.guestName}
                              <br />
                              <span className="reports-panel__muted">{b.guestPhone}</span>
                            </td>
                            <td>
                              {b.roomNumber}
                              <br />
                              <span className="reports-panel__muted">{b.categoryName}</span>
                            </td>
                            <td>
                              {formatDateOnly(b.checkInDate)}
                              <br />
                              <span className="reports-panel__muted">
                                {b.actualCheckInAt
                                  ? `In ${formatClockTime(b.actualCheckInAt, b.checkInDate)}`
                                  : 'Not arrived'}
                              </span>
                            </td>
                            <td>
                              {formatDateOnly(b.checkOutDate)}
                              <br />
                              <span className="reports-panel__muted">
                                {b.actualCheckOutAt
                                  ? `Out ${formatClockTime(b.actualCheckOutAt, b.checkOutDate)}`
                                  : 'Not checked out'}
                              </span>
                            </td>
                            <td>{b.nights}</td>
                            <td>
                              <span
                                className={`badge ${b.status === 'CANCELLED' ? 'badge--off' : 'badge--on'}`}
                              >
                                {BOOKING_STATUS_LABEL[b.status] || b.status}
                              </span>
                            </td>
                            <td>
                              {b.advanceAmount ? formatPrice(b.advanceAmount) : '—'}
                              {Boolean(b.advanceAmount) && b.advanceTenders?.length > 0 && (
                                <>
                                  <br />
                                  <span className="reports-panel__muted">{tendersLabel(b.advanceTenders)}</span>
                                </>
                              )}
                            </td>
                            {showTaxCols && (
                              <>
                                <td>{b.discountAmount != null ? formatPrice(b.discountAmount) : '—'}</td>
                                <td>{b.taxableValue != null ? formatPrice(b.taxableValue) : '—'}</td>
                                <td>{b.cgstAmount != null ? formatPrice(b.cgstAmount) : '—'}</td>
                                <td>{b.sgstAmount != null ? formatPrice(b.sgstAmount) : '—'}</td>
                                <td>{b.roundOff != null ? formatPrice(b.roundOff) : '—'}</td>
                              </>
                            )}
                            <td>
                              {b.billedAmount != null ? (
                                <>
                                  {formatPrice(b.billedAmount)}
                                  <br />
                                  <span className="reports-panel__muted">
                                    {DOCUMENT_TYPE_LABEL[b.documentType] || b.documentType}
                                  </span>
                                </>
                              ) : b.status === 'CANCELLED' ? (
                                <>
                                  —
                                  <br />
                                  <span className="reports-panel__muted">Cancelled · not billed</span>
                                </>
                              ) : (
                                <>
                                  —
                                  <br />
                                  <span className="reports-panel__muted">
                                    Not billed · booked {formatPrice(b.totalPrice)}
                                  </span>
                                </>
                              )}
                            </td>
                            <td>
                              {b.balanceCollected ? formatPrice(b.balanceCollected) : '—'}
                              {Boolean(b.balanceCollected) && b.balanceTenders?.length > 0 && (
                                <>
                                  <br />
                                  <span className="reports-panel__muted">{tendersLabel(b.balanceTenders)}</span>
                                </>
                              )}
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </div>
              )}
            </>
          )}
        </>
      )}

      {activeTab === 'bills' && <BillsReport lodge={lodge} />}

      {activeTab === 'financial' && <FinanceSummaryPanel lodge={lodge} permissions={permissions} fromDate={fromDate} toDate={toDate} gst={gst} />}

      {OVERVIEW_TABS.includes(activeTab) && (
        <>
          {(bookingsError || occupancyError || gstError) && (
            <div className="dash-card">
              <div className="dash-state">
                {bookingsError || occupancyError || gstError}
              </div>
            </div>
          )}
          {!bookingsError && !occupancyError && !gstError && validRange &&
            (!bookings || !occupancy || !gst ||
              (lodge?.hasEvents && !events && !eventsError) ||
              (lodge?.servesFood && !foodOrders && !foodOrdersError)) && (
            <div className="dash-card">
              <PageLoader inline label="Loading" />
            </div>
          )}
          {!bookingsError && !occupancyError && !gstError && bookings && occupancy && gst && (
            <>
              <AnalyticsOverview
                lodge={lodge}
                bookings={bookings}
                occupancy={occupancy}
                gst={gst}
                events={events}
                foodOrders={foodOrders}
                analytics={analyticsOverview}
                analyticsError={analyticsOverviewError}
                showComparison={showComparison}
                view={activeTab === 'overview' ? 'summary' : activeTab}
                permissions={permissions}
                fromDate={fromDate}
                toDate={toDate}
                onOpenSection={onOpenSection}
              />

            </>
          )}
        </>
      )}

      {activeTab === 'gst' && (
        <>
          {(gstError || occupancyError) && (
            <div className="dash-card">
              <div className="dash-state">{gstError || occupancyError}</div>
            </div>
          )}
          {!gstError && !occupancyError && validRange && (!gst || !occupancy) && (
            <div className="dash-card">
              <PageLoader inline label="Loading" />
            </div>
          )}
          {!gstError && !occupancyError && gst && occupancy && (
            <>
              <p className="reports-panel__section-label">GST totals — {reportPeriodLabel(fromDate, toDate)}</p>
              <div className="reports-panel__gst-strip">
                <div className="reports-panel__gst-cell">
                  <span className="reports-panel__gst-cell-label">Bills issued</span>
                  <span className="reports-panel__gst-cell-value">{gst.totals.count}</span>
                </div>
                <div className="reports-panel__gst-cell">
                  <span className="reports-panel__gst-cell-label">Taxable value</span>
                  <span className="reports-panel__gst-cell-value">{formatPrice(gst.totals.taxableValue)}</span>
                </div>
                <div className="reports-panel__gst-cell">
                  <span className="reports-panel__gst-cell-label">CGST collected</span>
                  <span className="reports-panel__gst-cell-value">{formatPrice(gst.totals.cgstAmount)}</span>
                </div>
                <div className="reports-panel__gst-cell">
                  <span className="reports-panel__gst-cell-label">SGST collected</span>
                  <span className="reports-panel__gst-cell-value">{formatPrice(gst.totals.sgstAmount)}</span>
                </div>
                <div className="reports-panel__gst-cell">
                  <span className="reports-panel__gst-cell-label">Liquor / drinks (non-GST)</span>
                  <span className="reports-panel__gst-cell-value">{formatPrice(gst.totals.nonGstValue)}</span>
                </div>
              </div>

              {gst.totals.nonGstBillValue > 0 && (
                <p className="reports-panel__hint">
                  The taxable value includes {formatPrice(gst.totals.nonGstBillValue)} from non-GST bills. Confirm with
                  your accountant how to report it.
                </p>
              )}

              {gst.manualSales?.count > 0 && (
                <p className="reports-panel__hint reports-panel__hint--error">
                  Not in this return: {gst.manualSales.count} sale voucher{gst.manualSales.count === 1 ? '' : 's'} typed in
                  Accounts, {formatPrice(gst.manualSales.amount)} including {formatPrice(gst.manualSales.tax)} tax. Check
                  them with your accountant before filing.
                </p>
              )}

              <SalesBySection data={gst.byStream} />

              <div className="analytics-grid-2">
                {documentTypeRowObjects.length > 0 && (
                  <div className="analytics-card">
                    <div className="analytics-card-head">
                      <span className="analytics-card-title">Tax collected by document type</span>
                    </div>
                    <div className="dash-table-scroll">
                      <table className="dash-table">
                        <thead>
                          <tr>
                            <SortTh label="Document type" sortKey="type" sort={documentTypeSort} onSort={toggleDocumentTypeSort} />
                            <SortTh label="Count" sortKey="count" sort={documentTypeSort} onSort={toggleDocumentTypeSort} />
                            <SortTh label="Taxable value" sortKey="taxableValue" sort={documentTypeSort} onSort={toggleDocumentTypeSort} />
                            <SortTh label="CGST" sortKey="cgstAmount" sort={documentTypeSort} onSort={toggleDocumentTypeSort} />
                            <SortTh label="SGST" sortKey="sgstAmount" sort={documentTypeSort} onSort={toggleDocumentTypeSort} />
                            <SortTh label="Total" sortKey="totalAmount" sort={documentTypeSort} onSort={toggleDocumentTypeSort} />
                          </tr>
                        </thead>
                        <tbody>
                          {sortedDocumentTypeRows.map((t) => (
                            <tr key={t.type}>
                              <td><span className="reports-panel__doc-chip">{DOCUMENT_LABEL[t.type] || t.type}</span></td>
                              <td>{t.count}</td>
                              <td>{formatPrice(t.taxableValue)}</td>
                              <td>{formatPrice(t.cgstAmount)}</td>
                              <td>{formatPrice(t.sgstAmount)}</td>
                              <td>{formatPrice(t.totalAmount)}</td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  </div>
                )}

                <div className="analytics-card">
                  <div className="analytics-card-head">
                    <span className="analytics-card-title">Tax collected by revenue stream</span>
                  </div>
                  {taxByStreamRows.length > 0 ? (
                    <BarList rows={taxByStreamRows} tone="brand" formatValue={(v) => `${formatPrice(v)} tax`} />
                  ) : (
                    <p className="analytics-empty">No tax collected in this period.</p>
                  )}
                  <div className="analytics-card-meta">
                    GST only. The bar&apos;s own tax on drinks is not GST and is not shown here.
                  </div>
                </div>
              </div>

              <p className="reports-panel__section-label">Bills issued</p>

              {gst.invoices.length === 0 ? (
                <div className="dash-card">
                  <div className="dash-state">No bills issued in this date range.</div>
                </div>
              ) : (
                <div className="dash-card">
                  <div className="dash-table-scroll">
                    <table className="dash-table">
                      <thead>
                        <tr>
                          <SortTh label="Invoice" sortKey="invoiceNumber" sort={gstInvoiceSort} onSort={toggleGstInvoiceSort} />
                          <SortTh label="Date" sortKey="createdAt" sort={gstInvoiceSort} onSort={toggleGstInvoiceSort} />
                          <SortTh label="Guest" sortKey="guestName" sort={gstInvoiceSort} onSort={toggleGstInvoiceSort} />
                          <th>Section</th>
                          <SortTh label="Type" sortKey="documentType" sort={gstInvoiceSort} onSort={toggleGstInvoiceSort} />
                          <SortTh label="CGST" sortKey="cgstAmount" sort={gstInvoiceSort} onSort={toggleGstInvoiceSort} />
                          <SortTh label="SGST" sortKey="sgstAmount" sort={gstInvoiceSort} onSort={toggleGstInvoiceSort} />
                          <SortTh label="Total" sortKey="totalAmount" sort={gstInvoiceSort} onSort={toggleGstInvoiceSort} />
                        </tr>
                      </thead>
                      <tbody>
                        {sortedGstInvoices.map((inv) => (
                          <tr key={inv.id}>
                            <td>{inv.invoiceNumber}</td>
                            <td>{formatTimestamp(inv.createdAt)}</td>
                            <td>{inv.guestName}</td>
                            <td>{(inv.sections || []).join(', ')}</td>
                            <td><span className="reports-panel__doc-chip">{DOCUMENT_LABEL[inv.documentType] || inv.documentType}</span></td>
                            <td>{formatPrice(inv.cgstAmount)}</td>
                            <td>{formatPrice(inv.sgstAmount)}</td>
                            <td>{formatPrice(inv.totalAmount)}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </div>
              )}

              {occupancy.totalRooms > 0 && (
                <>
                  <p className="reports-panel__section-label">Daily occupancy</p>
                  <div className="dash-card">
                    <div className="dash-table-scroll">
                      <table className="dash-table">
                        <thead>
                          <tr>
                            <SortTh label="Date" sortKey="date" sort={occupancySort} onSort={toggleOccupancySort} />
                            <SortTh label="Occupied" sortKey="occupiedRooms" sort={occupancySort} onSort={toggleOccupancySort} />
                            <SortTh label="Occupancy" sortKey="occupancyPercent" sort={occupancySort} onSort={toggleOccupancySort} />
                          </tr>
                        </thead>
                        <tbody>
                          {sortedOccupancyDays.map((d) => (
                            <tr key={d.date}>
                              <td>{formatDateOnly(d.date)}</td>
                              <td>
                                {d.occupiedRooms} / {d.totalRooms}
                              </td>
                              <td>{d.occupancyPercent}%</td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  </div>
                </>
              )}
            </>
          )}
        </>
      )}

      {activeTab === 'profitLoss' && (
        <>
          <InsightList items={profitInsights(profitLoss)} />
          <div className="reports-panel__table-bar">
            <p className="reports-panel__section-label">Profit &amp; Loss — {plGranularity === 'year' ? 'Yearly' : 'Monthly'}</p>
            <div className="reports-panel__pl-controls">
              <div className="reports-panel__pl-switch" role="group" aria-label="P&amp;L period format">
                <button type="button" className={plGranularity === 'year' ? 'is-active' : ''} onClick={() => setPlGranularity('year')}>Yearly</button>
                <button type="button" className={plGranularity === 'month' ? 'is-active' : ''} onClick={() => setPlGranularity('month')}>Monthly</button>
              </div>
              <label className="reports-panel__pl-unit">
                <span>Units</span>
                <select value={plUnit} onChange={(event) => setPlUnit(event.target.value)}>
                  <option value="actual">₹ actual</option>
                  <option value="lakh">₹ lakh</option>
                  <option value="crore">₹ crore</option>
                </select>
              </label>
            </div>
          </div>
          {plHistoryError && <div className="dash-card"><div className="dash-state">{plHistoryError}</div></div>}
          {!plHistoryError && !plHistory && <div className="dash-card"><PageLoader inline label="Loading multi-year history" /></div>}
          {plHistory && (
            <div className="dash-card reports-panel__pl-card">
              <div className="dash-table-scroll">
                <table className="dash-table dash-table--sheet reports-panel__pl-history">
                  <thead>
                    <tr>
                      <th>Particulars</th>
                      {plHistory.columns.map((column) => (
                        <th key={column.label} title={`${formatDateOnly(column.fromDate)} – ${formatDateOnly(column.toDate)}`}>
                          {column.label}
                        </th>
                      ))}
                    </tr>
                  </thead>
                  <tbody>
                    {PL_HISTORY_ROWS.map((row) => (
                      <tr key={row.key} className={row.emphasis ? 'reports-panel__pl-history-emphasis' : ''}>
                        <th scope="row">{row.label}</th>
                        {plHistory.columns.map((column) => {
                          const raw = row.value ? row.value(column) : column[row.key];
                          if (raw == null) return <td key={column.label}>—</td>;
                          if (row.kind === 'percent') return <td key={column.label}>{raw.toFixed(2)}%</td>;
                          const divisor = plUnit === 'lakh' ? 100000 : plUnit === 'crore' ? 10000000 : 1;
                          const amount = raw / divisor;
                          return <td key={column.label}>{plUnit === 'actual' ? formatPrice(amount) : `₹${amount.toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`}</td>;
                        })}
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
              <div className="analytics-card-meta">{plGranularity === 'year' ? 'Financial years run April to March. The current year ends today; TTM covers the trailing 12 months.' : 'Monthly figures follow calendar months; the current month ends today.'} Hover a column heading for its dates.</div>
            </div>
          )}
          {profitLossError && (
            <div className="dash-card">
              <div className="dash-state">{profitLossError}</div>
            </div>
          )}
          {!profitLossError && validRange && !profitLoss && (
            <div className="dash-card">
              <PageLoader inline label="Loading" />
            </div>
          )}
          {!profitLossError && profitLoss && (
            <>
              <p className="reports-panel__section-label">Profit &amp; Loss — {reportPeriodLabel(fromDate, toDate)}</p>
              <div className="reports-panel__stat-grid">
                <div className="reports-panel__stat reports-panel__stat--positive">
                  <span className="reports-panel__stat-label">Sales (without tax)</span>
                  <span className="reports-panel__stat-value">{formatPrice(profitLoss.sales)}</span>
                </div>
                <div className="reports-panel__stat reports-panel__stat--warning">
                  <span className="reports-panel__stat-label">Expenses</span>
                  <span className="reports-panel__stat-value">{formatPrice(profitLoss.expenses.totalExpenses)}</span>
                </div>
                <div className="reports-panel__stat reports-panel__stat--warning">
                  <span className="reports-panel__stat-label">Depreciation</span>
                  <span className="reports-panel__stat-value">{formatPrice(profitLoss.depreciation.totalDepreciation)}</span>
                </div>
                <div className={`reports-panel__stat ${profitLoss.netProfit >= 0 ? 'reports-panel__stat--positive' : 'reports-panel__stat--warning'} reports-panel__stat--accent`}>
                  <span className="reports-panel__stat-label">{profitLoss.netProfit >= 0 ? 'Net profit' : 'Net loss'}</span>
                  <span className="reports-panel__stat-value">{formatPrice(Math.abs(profitLoss.netProfit))}</span>
                </div>
              </div>

              <div className="analytics-grid-2">
                <div className="analytics-card">
                  <div className="analytics-card-head">
                    <span className="analytics-card-title">Profit &amp; Loss statement</span>
                  </div>
                  <div className="dash-table-scroll">
                    <table className="dash-table">
                      <thead>
                        <tr>
                          <th>Particulars</th>
                          <th className="dash-table__num">Amount</th>
                        </tr>
                      </thead>
                      <tbody>
                        {[
                          ['Room', profitLoss.revenue.roomRevenue],
                          ['Restaurant', profitLoss.revenue.foodRevenue],
                          ['Bar', profitLoss.revenue.barRevenue],
                          ['Events & functions', profitLoss.revenue.functionRevenue],
                          ['Other services', profitLoss.revenue.serviceRevenue],
                          ['Sale vouchers typed in Accounts', profitLoss.revenue.manualSales],
                          ['Cancellation charges kept', profitLoss.cancellationCharges.total],
                        ]
                          .filter(([, value]) => value)
                          .map(([label, value]) => (
                            <tr key={label}>
                              <td>{label}</td>
                              <td className="dash-table__num">{formatPrice(value)}</td>
                            </tr>
                          ))}
                        {[
                          ['Total sales', profitLoss.sales, true],
                          ['Less: expenses', -profitLoss.expenses.totalExpenses],
                          ['Operating profit', profitLoss.operatingProfit, true],
                          ['Add: other income', profitLoss.otherIncome.totalOtherIncome],
                          ['Less: interest', profitLoss.interest == null ? null : -profitLoss.interest],
                          ['Less: depreciation', -profitLoss.depreciation.totalDepreciation],
                          ['Profit before tax', profitLoss.profitBeforeTax, true],
                          ['Less: income tax paid', profitLoss.tax == null ? null : -profitLoss.tax],
                          ['Net profit', profitLoss.netProfit, true],
                        ].map(([label, value, strong]) => (
                          <tr key={label}>
                            <td>{strong ? <b>{label}</b> : label}</td>
                            <td className="dash-table__num">
                              {value == null ? 'Not set up' : <>{value < 0 ? '− ' : ''}{strong ? <b>{formatPrice(Math.abs(value))}</b> : formatPrice(Math.abs(value))}</>}
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                  <div className="analytics-card-meta">
                    Sales are without GST and bar tax. Interest and income tax come from expense categories marked as such.
                  </div>
                </div>

                <div className="analytics-card">
                  <div className="analytics-card-head">
                    <span className="analytics-card-title">Expenses by category</span>
                  </div>
                  {profitLoss.expenses.byCategory.length === 0 ? (
                    <p className="analytics-empty">No expenses logged in this period.</p>
                  ) : (
                    <div className="dash-table-scroll">
                      <table className="dash-table">
                        <thead>
                          <tr>
                            <th>Category</th>
                            <th>Amount</th>
                          </tr>
                        </thead>
                        <tbody>
                          {profitLoss.expenses.byCategory.map((c) => (
                            <tr key={c.categoryId}>
                              <td>{c.categoryName}</td>
                              <td>{formatPrice(c.amount)}</td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  )}
                  <div className="analytics-card-meta">Asset purchase cost is excluded here — it's recovered through depreciation instead.</div>
                </div>
              </div>

              <SalesBySection data={profitLoss.revenue.byStream} title="Where the sales came from" />

              {profitLoss.reconciliation?.length > 0 && (
                <>
                  <p className="reports-panel__section-label">Reconciliation with the Sales ledger</p>
                  <div className="dash-card">
                    <div className="dash-table-scroll">
                      <table className="dash-table">
                        <tbody>
                          {profitLoss.reconciliation.map((line) => (
                            <tr key={line.label}>
                              <td>{line.label}</td>
                              <td className="dash-table__num">
                                {line.amount < 0 ? '− ' : ''}{formatPrice(Math.abs(line.amount))}
                              </td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  </div>
                </>
              )}

              <p className="reports-panel__section-label">Depreciation — asset book values</p>
              {profitLoss.depreciation.skipped.length > 0 && (
                <div className="dash-card">
                  <div className="dash-state">
                    {profitLoss.depreciation.skipped.length} asset{profitLoss.depreciation.skipped.length === 1 ? '' : 's'} not depreciated: {profitLoss.depreciation.skipped.map((s) => `${s.name} (${s.reason})`).join(', ')}
                  </div>
                </div>
              )}
              {profitLoss.depreciation.byAsset.length === 0 ? (
                <div className="dash-card">
                  <div className="dash-state">No assets have a purchase cost, date, and category depreciation rate set.</div>
                </div>
              ) : (
                <div className="dash-card">
                  <div className="dash-table-scroll">
                    <table className="dash-table">
                      <thead>
                        <tr>
                          <th>Asset</th>
                          <th>Category</th>
                          <th>Depreciation this period</th>
                          <th>Book value</th>
                        </tr>
                      </thead>
                      <tbody>
                        {profitLoss.depreciation.byAsset.map((a) => (
                          <tr key={a.id}>
                            <td>{a.name}</td>
                            <td>{a.categoryName}</td>
                            <td>{formatPrice(a.periodDepreciation)}</td>
                            <td>{formatPrice(a.bookValue)}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </div>
              )}
            </>
          )}
        </>
      )}

      {activeTab === 'events' && (
        <>
          <InsightList items={eventInsights(events)} />
          {eventsError && (
            <div className="dash-card">
              <div className="dash-state">{eventsError}</div>
            </div>
          )}
          {!eventsError && validRange && !events && (
            <div className="dash-card">
              <PageLoader inline label="Loading" />
            </div>
          )}
          {!eventsError && events && (
            <>
              <FunctionsAnalytics
                analytics={analyticsOverview}
                loading={!analyticsOverview && !analyticsOverviewError}
                error={analyticsOverviewError}
              />

              <p className="reports-panel__section-label">This period at a glance</p>
              <div className="reports-panel__stat-grid">
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Functions</span>
                  <span className="reports-panel__stat-value">{events.summary.totalEvents}</span>
                </div>
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Settled</span>
                  <span className="reports-panel__stat-value">{events.summary.byStatus.SETTLED || 0}</span>
                </div>
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Confirmed</span>
                  <span className="reports-panel__stat-value">{events.summary.byStatus.CONFIRMED || 0}</span>
                </div>
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Cancelled</span>
                  <span className="reports-panel__stat-value">{events.summary.cancelled.count}</span>
                </div>
                <div className="reports-panel__stat reports-panel__stat--accent">
                  <span className="reports-panel__stat-label">Total value (without drafts)</span>
                  <span className="reports-panel__stat-value">{formatPrice(events.summary.totals.totalAmount)}</span>
                </div>
                <div className="reports-panel__stat reports-panel__stat--positive">
                  <span className="reports-panel__stat-label">Advance held</span>
                  <span className="reports-panel__stat-value">{formatPrice(events.summary.totals.advanceAmount)}</span>
                </div>
              </div>

              {events.summary.drafts?.count > 0 && (
                <p className="reports-panel__hint">
                  {events.summary.drafts.count} draft{events.summary.drafts.count === 1 ? '' : 's'} worth{' '}
                  {formatPrice(events.summary.drafts.value)} are listed below but not counted in any total. Billed
                  functions show the amount on their bill.
                </p>
              )}

              {eventsDownloadError && (
                <p className="reports-panel__hint reports-panel__hint--error">{eventsDownloadError}</p>
              )}
              {eventsPreviewOpen && eventsPreviewUrl && (
                <ReportPreviewModal
                  title="Events report preview"
                  url={eventsPreviewUrl}
                  onClose={() => setEventsPreviewOpen(false)}
                />
              )}

              <p className="reports-panel__section-label">Functions &amp; events</p>

              {events.events.length === 0 ? (
                <div className="dash-card">
                  <div className="dash-state">No functions in this period.</div>
                </div>
              ) : (
                <div className="dash-card">
                  <div className="dash-table-scroll">
                    <table className="dash-table">
                      <thead>
                        <tr>
                          <SortTh label="Bill no." sortKey="invoiceNumber" sort={eventSort} onSort={toggleEventSort} />
                          <SortTh label="Function" sortKey="title" sort={eventSort} onSort={toggleEventSort} />
                          <SortTh label="Organiser" sortKey="organiserName" sort={eventSort} onSort={toggleEventSort} />
                          <SortTh label="Venue" sortKey="venueName" sort={eventSort} onSort={toggleEventSort} />
                          <SortTh label="Date" sortKey="startAt" sort={eventSort} onSort={toggleEventSort} />
                          <SortTh label="Pax" sortKey="pax" sort={eventSort} onSort={toggleEventSort} />
                          <SortTh label="Status" sortKey="status" sort={eventSort} onSort={toggleEventSort} />
                          <SortTh label="Advance" sortKey="advanceAmount" sort={eventSort} onSort={toggleEventSort} />
                          <SortTh label="Total" sortKey="totalAmount" sort={eventSort} onSort={toggleEventSort} />
                          <SortTh label="On credit" sortKey="creditAmount" sort={eventSort} onSort={toggleEventSort} />
                          <SortTh label="Balance due" sortKey="balanceDue" sort={eventSort} onSort={toggleEventSort} />
                        </tr>
                      </thead>
                      <tbody>
                        {sortedEvents.map((ev) => (
                          <tr key={ev.id}>
                            <td>{ev.invoiceNumber || '—'}</td>
                            <td>
                              {ev.title}
                              <br />
                              <span className="reports-panel__muted">
                                {EVENT_TYPE_LABEL[ev.eventType] || ev.eventType}
                              </span>
                            </td>
                            <td>
                              {ev.organiserName}
                              <br />
                              <span className="reports-panel__muted">{ev.organiserPhone}</span>
                            </td>
                            <td>{ev.venueName}</td>
                            <td>{formatTimestamp(ev.startAt)}</td>
                            <td>{ev.finalPax ?? ev.guaranteedPax ?? ev.expectedPax}</td>
                            <td>
                              <span
                                className={`badge ${ev.status === 'CANCELLED' ? 'badge--off' : 'badge--on'}`}
                              >
                                {EVENT_STATUS_LABEL[ev.status] || ev.status}
                              </span>
                            </td>
                            <td>{ev.advanceAmount ? formatPrice(ev.advanceAmount) : '—'}</td>
                            <td>{formatPrice(ev.totalAmount)}</td>
                            <td>
                              {ev.creditAmount ? formatPrice(ev.creditAmount) : '—'}
                              {ev.creditParty && (
                                <>
                                  <br />
                                  <span className="reports-panel__muted">{ev.creditParty}</span>
                                </>
                              )}
                            </td>
                            <td>{ev.balanceDue ? formatPrice(ev.balanceDue) : '—'}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </div>
              )}
            </>
          )}
        </>
      )}

      {activeTab === 'services' && (
        <>
          <InsightList items={serviceInsights(servicesReport)} />
          {servicesReportError && (
            <div className="dash-card">
              <div className="dash-state">{servicesReportError}</div>
            </div>
          )}
          {!servicesReportError && validRange && !servicesReport && (
            <div className="dash-card">
              <PageLoader inline label="Loading" />
            </div>
          )}
          {!servicesReportError && servicesReport && (
            <>
              <p className="reports-panel__section-label">This period at a glance</p>
              <div className="reports-panel__stat-grid">
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Uses</span>
                  <span className="reports-panel__stat-value">{servicesReport.totals.count}</span>
                  {servicesReport.totals.cancelledCount > 0 && (
                    <span className="reports-panel__muted">{servicesReport.totals.cancelledCount} cancelled</span>
                  )}
                </div>
                <div className="reports-panel__stat reports-panel__stat--positive">
                  <span className="reports-panel__stat-label">Billed (before bill discount)</span>
                  <span className="reports-panel__stat-value">{formatPrice(servicesReport.totals.billedValue)}</span>
                </div>
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Completed, not billed</span>
                  <span className="reports-panel__stat-value">{formatPrice(servicesReport.totals.unbilledValue)}</span>
                </div>
                {servicesReport.totals.voidedCount > 0 && (
                  <div className="reports-panel__stat">
                    <span className="reports-panel__stat-label">Voided bills</span>
                    <span className="reports-panel__stat-value">{servicesReport.totals.voidedCount}</span>
                    <span className="reports-panel__muted">not counted</span>
                  </div>
                )}
              </div>

              {servicesDownloadError && (
                <p className="reports-panel__hint reports-panel__hint--error">{servicesDownloadError}</p>
              )}
              {servicesPreviewOpen && servicesPreviewUrl && (
                <ReportPreviewModal
                  title="Other services report preview"
                  url={servicesPreviewUrl}
                  onClose={() => setServicesPreviewOpen(false)}
                />
              )}

              <p className="reports-panel__section-label">By service</p>
              {servicesReport.byService.length === 0 ? (
                <div className="dash-card">
                  <div className="dash-state">No services used in this period.</div>
                </div>
              ) : (
                <div className="dash-card">
                  <div className="dash-table-scroll">
                    <table className="dash-table">
                      <thead>
                        <tr>
                          <SortTh label="Service" sortKey="serviceName" sort={serviceSort} onSort={toggleServiceSort} />
                          <SortTh label="Uses" sortKey="uses" sort={serviceSort} onSort={toggleServiceSort} />
                          <SortTh label="Quantity" sortKey="quantity" sort={serviceSort} onSort={toggleServiceSort} />
                          <SortTh label="Value" sortKey="value" sort={serviceSort} onSort={toggleServiceSort} />
                        </tr>
                      </thead>
                      <tbody>
                        {sortedServices.map((s) => (
                          <tr key={s.serviceName}>
                            <td>{s.serviceName}</td>
                            <td>{s.uses}</td>
                            <td>{s.quantity}</td>
                            <td>{formatPrice(s.value)}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </div>
              )}

              <p className="reports-panel__section-label">Every use</p>
              {servicesReport.usages.length > 0 && (
                <div className="dash-card">
                  <div className="dash-table-scroll">
                    <table className="dash-table">
                      <thead>
                        <tr>
                          <SortTh label="Started" sortKey="startedAt" sort={serviceUsageSort} onSort={toggleServiceUsageSort} />
                          <SortTh label="Service" sortKey="serviceName" sort={serviceUsageSort} onSort={toggleServiceUsageSort} />
                          <SortTh label="Guest" sortKey="guestName" sort={serviceUsageSort} onSort={toggleServiceUsageSort} />
                          <SortTh label="Status" sortKey="status" sort={serviceUsageSort} onSort={toggleServiceUsageSort} />
                          <SortTh label="Bill no." sortKey="invoiceNumber" sort={serviceUsageSort} onSort={toggleServiceUsageSort} />
                          <SortTh label="Amount" sortKey="lineTotal" sort={serviceUsageSort} onSort={toggleServiceUsageSort} />
                        </tr>
                      </thead>
                      <tbody>
                        {sortedServiceUsages.map((u) => (
                          <tr key={u.id}>
                            <td>{formatTimestamp(u.startedAt)}</td>
                            <td>
                              {u.serviceName} × {u.quantity}
                            </td>
                            <td>
                              {u.guestName || '—'}
                              {u.roomNumber && (
                                <>
                                  <br />
                                  <span className="reports-panel__muted">Room {u.roomNumber}</span>
                                </>
                              )}
                            </td>
                            <td>
                              <span className={`badge ${u.status === 'CANCELLED' || u.voided ? 'badge--off' : 'badge--on'}`}>
                                {u.voided ? 'Voided' : u.status === 'IN_USE' ? 'In use' : u.status === 'COMPLETED' ? 'Completed' : 'Cancelled'}
                              </span>
                            </td>
                            <td>{u.invoiceNumber || (u.onRoomBill ? 'Room bill' : '—')}</td>
                            <td>{formatPrice(u.lineTotal)}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </div>
              )}
            </>
          )}
        </>
      )}

      {activeTab === 'laundry' && (
        <>
          <InsightList items={laundryInsights(laundryReport)} />
          {laundryReportError && (
            <div className="dash-card">
              <div className="dash-state">{laundryReportError}</div>
            </div>
          )}
          {!laundryReportError && validRange && !laundryReport && (
            <div className="dash-card">
              <PageLoader inline label="Loading" />
            </div>
          )}
          {!laundryReportError && laundryReport && (
            <>
              <p className="reports-panel__section-label">Hotel laundry in this period</p>
              <div className="reports-panel__stat-grid">
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Sent for washing</span>
                  <span className="reports-panel__stat-value">{laundryReport.linen.totals.sent}</span>
                </div>
                <div className="reports-panel__stat reports-panel__stat--positive">
                  <span className="reports-panel__stat-label">Received washed</span>
                  <span className="reports-panel__stat-value">{laundryReport.linen.totals.received}</span>
                </div>
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Lost</span>
                  <span className="reports-panel__stat-value">{laundryReport.linen.totals.lost}</span>
                </div>
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Damaged</span>
                  <span className="reports-panel__stat-value">{laundryReport.linen.totals.damaged}</span>
                </div>
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">In wash now</span>
                  <span className="reports-panel__stat-value">{laundryReport.linen.totals.inWashNow}</span>
                  <span className="reports-panel__muted">today, not the period</span>
                </div>
              </div>

              {laundryDownloadError && (
                <p className="reports-panel__hint reports-panel__hint--error">{laundryDownloadError}</p>
              )}
              {laundryPreviewOpen && laundryPreviewUrl && (
                <ReportPreviewModal
                  title="Laundry report preview"
                  url={laundryPreviewUrl}
                  onClose={() => setLaundryPreviewOpen(false)}
                />
              )}

              <p className="reports-panel__section-label">By linen item</p>
              <div className="dash-card">
                {laundryReport.linen.byItem.length === 0 ? (
                  <div className="dash-state">No linen items yet. Add them under Laundry → Hotel Laundry.</div>
                ) : (
                  <div className="dash-table-scroll">
                    <table className="dash-table">
                      <thead>
                        <tr>
                          <SortTh label="Item" sortKey="name" sort={linenItemSort} onSort={toggleLinenItemSort} />
                          <SortTh label="Changed in rooms" sortKey="changed" sort={linenItemSort} onSort={toggleLinenItemSort} />
                          <SortTh label="Sent" sortKey="sent" sort={linenItemSort} onSort={toggleLinenItemSort} />
                          <SortTh label="Received" sortKey="received" sort={linenItemSort} onSort={toggleLinenItemSort} />
                          <SortTh label="Lost" sortKey="lost" sort={linenItemSort} onSort={toggleLinenItemSort} />
                          <SortTh label="Damaged" sortKey="damaged" sort={linenItemSort} onSort={toggleLinenItemSort} />
                          <SortTh label="Owned now" sortKey="owned" sort={linenItemSort} onSort={toggleLinenItemSort} />
                          <SortTh label="In wash now" sortKey="inWashNow" sort={linenItemSort} onSort={toggleLinenItemSort} />
                        </tr>
                      </thead>
                      <tbody>
                        {sortedLinenItems.map((i) => (
                          <tr key={i.name}>
                            <td>{i.name}</td>
                            <td>{i.changed}</td>
                            <td>{i.sent}</td>
                            <td>{i.received}</td>
                            <td>{i.lost}</td>
                            <td>{i.damaged}</td>
                            <td>{i.owned}</td>
                            <td>{i.inWashNow}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>

              <p className="reports-panel__section-label">By who washed it</p>
              <div className="dash-card">
                {laundryReport.linen.byWasher.length === 0 ? (
                  <div className="dash-state">Nothing was sent for washing in this period.</div>
                ) : (
                  <div className="dash-table-scroll">
                    <table className="dash-table">
                      <thead>
                        <tr>
                          <SortTh label="Washed by" sortKey="washedBy" sort={linenWasherSort} onSort={toggleLinenWasherSort} />
                          <SortTh label="Sent" sortKey="sent" sort={linenWasherSort} onSort={toggleLinenWasherSort} />
                          <SortTh label="Received" sortKey="received" sort={linenWasherSort} onSort={toggleLinenWasherSort} />
                          <SortTh label="Lost" sortKey="lost" sort={linenWasherSort} onSort={toggleLinenWasherSort} />
                          <SortTh label="Damaged" sortKey="damaged" sort={linenWasherSort} onSort={toggleLinenWasherSort} />
                          <SortTh label="Not back" sortKey="notBack" sort={linenWasherSort} onSort={toggleLinenWasherSort} />
                          <SortTh label="Charged" sortKey="charge" sort={linenWasherSort} onSort={toggleLinenWasherSort} />
                        </tr>
                      </thead>
                      <tbody>
                        {sortedLinenWashers.map((w) => (
                          <tr key={w.washedBy || '-'}>
                            <td>{w.washedBy || <span className="reports-panel__muted">Not recorded</span>}</td>
                            <td>{w.sent}</td>
                            <td>{w.received}</td>
                            <td>{w.lost}</td>
                            <td>{w.damaged}</td>
                            <td>{w.notBack}</td>
                            <td>{w.charge > 0 ? formatPrice(w.charge) : '—'}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>

              {lodge?.hasOtherServices && (
                <>
                  <p className="reports-panel__section-label">Guest laundry taken in this period</p>
                  <div className="reports-panel__stat-grid">
                    <div className="reports-panel__stat">
                      <span className="reports-panel__stat-label">Orders taken in</span>
                      <span className="reports-panel__stat-value">{laundryReport.guest.totals.takenIn}</span>
                      {laundryReport.guest.totals.cancelled > 0 && (
                        <span className="reports-panel__muted">{laundryReport.guest.totals.cancelled} cancelled</span>
                      )}
                    </div>
                    <div className="reports-panel__stat">
                      <span className="reports-panel__stat-label">Pieces</span>
                      <span className="reports-panel__stat-value">{laundryReport.guest.totals.pieces}</span>
                    </div>
                    <div className="reports-panel__stat reports-panel__stat--positive">
                      <span className="reports-panel__stat-label">Handed over</span>
                      <span className="reports-panel__stat-value">{formatPrice(laundryReport.guest.totals.handedOverValue)}</span>
                      <span className="reports-panel__muted">{laundryReport.guest.totals.handedOver} orders</span>
                    </div>
                    <div className="reports-panel__stat">
                      <span className="reports-panel__stat-label">Still open</span>
                      <span className="reports-panel__stat-value">{formatPrice(laundryReport.guest.totals.openValue)}</span>
                      <span className="reports-panel__muted">{laundryReport.guest.totals.open} orders</span>
                    </div>
                    {laundryReport.guest.totals.vendorCharge > 0 && (
                      <div className="reports-panel__stat">
                        <span className="reports-panel__stat-label">Vendor prices</span>
                        <span className="reports-panel__stat-value">{formatPrice(laundryReport.guest.totals.vendorCharge)}</span>
                        <span className="reports-panel__muted">what vendors charged the lodge</span>
                      </div>
                    )}
                    <div className={`reports-panel__stat ${laundryReport.guest.totals.profit >= 0 ? 'reports-panel__stat--positive' : 'reports-panel__stat--warning'}`}>
                      <span className="reports-panel__stat-label">Profit</span>
                      <span className="reports-panel__stat-value">{formatPrice(laundryReport.guest.totals.profit)}</span>
                      <span className="reports-panel__muted">handed over, minus vendor price</span>
                    </div>
                  </div>
                  <p className="reports-panel__muted">
                    Handed over, Still open and Vendor prices are already counted in Other services and on the bills — shown
                    here for information only. The vendor price itself is also logged under the Laundry expense category, so
                    it reduces the lodge&rsquo;s Profit &amp; Loss there, same as any other expense.
                  </p>

                  {laundryReport.guest.orders.length > 0 && (
                    <div className="dash-card">
                      <div className="dash-table-scroll">
                        <table className="dash-table">
                          <thead>
                            <tr>
                              <SortTh label="Tag" sortKey="tagNumber" sort={guestLaundrySort} onSort={toggleGuestLaundrySort} />
                              <SortTh label="Guest" sortKey="guestName" sort={guestLaundrySort} onSort={toggleGuestLaundrySort} />
                              <SortTh label="Pieces" sortKey="pieces" sort={guestLaundrySort} onSort={toggleGuestLaundrySort} />
                              <SortTh label="Status" sortKey="status" sort={guestLaundrySort} onSort={toggleGuestLaundrySort} />
                              <SortTh label="Taken in" sortKey="receivedAt" sort={guestLaundrySort} onSort={toggleGuestLaundrySort} />
                              <SortTh label="Handed over" sortKey="deliveredAt" sort={guestLaundrySort} onSort={toggleGuestLaundrySort} />
                              <SortTh label="Amount" sortKey="total" sort={guestLaundrySort} onSort={toggleGuestLaundrySort} />
                              <SortTh label="Profit" sortKey="profit" sort={guestLaundrySort} onSort={toggleGuestLaundrySort} />
                            </tr>
                          </thead>
                          <tbody>
                            {sortedGuestLaundry.map((o) => (
                              <tr key={o.id}>
                                <td>{o.tagNumber}</td>
                                <td>
                                  {o.guestName || '—'}
                                  <br />
                                  <span className="reports-panel__muted">{o.roomNumber ? `Room ${o.roomNumber}` : 'Walk-in'}</span>
                                </td>
                                <td>{o.pieces}</td>
                                <td>
                                  <span className={`badge ${o.status === 'CANCELLED' ? 'badge--off' : 'badge--on'}`}>
                                    {LAUNDRY_ORDER_STATUS_LABEL[o.status] || o.status}
                                  </span>
                                </td>
                                <td>{formatTimestamp(o.receivedAt)}</td>
                                <td>{o.deliveredAt ? formatTimestamp(o.deliveredAt) : '—'}</td>
                                <td>{formatPrice(o.total)}</td>
                                <td>{o.profit == null ? '—' : formatPrice(o.profit)}</td>
                              </tr>
                            ))}
                          </tbody>
                        </table>
                      </div>
                    </div>
                  )}
                </>
              )}
            </>
          )}
        </>
      )}

      {activeTab === 'feedback' && (
        <>
          {feedbackReportError && (
            <div className="dash-card">
              <div className="dash-state">{feedbackReportError}</div>
            </div>
          )}
          {!feedbackReportError && validRange && !feedbackReport && (
            <div className="dash-card">
              <PageLoader inline label="Loading" />
            </div>
          )}
          {!feedbackReportError && feedbackReport && (
            <>
              <p className="reports-panel__section-label">Submitted feedback in this period</p>
              <div className="reports-panel__stat-grid">
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Responses</span>
                  <span className="reports-panel__stat-value">{feedbackReport.totals.count}</span>
                </div>
                <div className={`reports-panel__stat ${feedbackReport.totals.averageRating == null || feedbackReport.totals.averageRating >= 4 ? 'reports-panel__stat--positive' : 'reports-panel__stat--warning'}`}>
                  <span className="reports-panel__stat-label">Average rating</span>
                  <span className="reports-panel__stat-value">
                    {feedbackReport.totals.averageRating == null ? '—' : `${feedbackReport.totals.averageRating} / 5`}
                  </span>
                </div>
              </div>

              {feedbackReport.responses.length === 0 ? (
                <p className="reports-panel__muted">No feedback has been submitted in this period yet.</p>
              ) : (
                <div className="dash-card">
                  <div className="dash-table-scroll">
                    <table className="dash-table">
                      <thead>
                        <tr>
                          <th>Guest / Organiser</th>
                          <th>Stay / Event date</th>
                          <th>Rating</th>
                          <th>Comment</th>
                          <th>Submitted</th>
                        </tr>
                      </thead>
                      <tbody>
                        {feedbackReport.responses.map((r) => (
                          <tr key={r.id}>
                            <td>{r.guestName || '—'}</td>
                            <td>{formatDateOnly(String(r.checkOutDate).slice(0, 10))}</td>
                            <td>{'★'.repeat(r.rating)}{'☆'.repeat(5 - r.rating)}</td>
                            <td>{r.comment || <span className="reports-panel__muted">No comment</span>}</td>
                            <td>{formatTimestamp(r.submittedAt)}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </div>
              )}
            </>
          )}
        </>
      )}

      {activeTab === 'bar' && validRange && <BarReports from={fromDate} to={toDate} lodgeName={lodge?.name} viewHost={barViewHost} actionsHost={barActionsHost} />}

      {activeTab === 'food' && (
        <>
          <InsightList items={foodInsights(foodOrders, analyticsOverview?.ordersByHour)} />
          {foodOrdersError && (
            <div className="dash-card">
              <div className="dash-state">{foodOrdersError}</div>
            </div>
          )}
          {!foodOrdersError && validRange && !foodOrders && (
            <div className="dash-card">
              <PageLoader inline label="Loading" />
            </div>
          )}
          {!foodOrdersError && foodOrders && (
            <>
              <p className="reports-panel__section-label">This period at a glance</p>
              <div className="reports-panel__stat-grid">
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Orders</span>
                  <span className="reports-panel__stat-value">{foodOrders.summary.totalOrders}</span>
                </div>
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Delivered</span>
                  <span className="reports-panel__stat-value">{foodOrders.summary.deliveredCount}</span>
                </div>
                <div className="reports-panel__stat">
                  <span className="reports-panel__stat-label">Cancelled</span>
                  <span className="reports-panel__stat-value">{foodOrders.summary.cancelledCount}</span>
                </div>
                {foodOrders.summary.voidedCount > 0 && (
                  <div className="reports-panel__stat">
                    <span className="reports-panel__stat-label">Voided bills</span>
                    <span className="reports-panel__stat-value">{foodOrders.summary.voidedCount}</span>
                    <span className="reports-panel__muted">{formatPrice(foodOrders.summary.voidedValue)} not counted</span>
                  </div>
                )}
                <div className="reports-panel__stat reports-panel__stat--positive">
                  <span className="reports-panel__stat-label">Billed orders (before bill discount)</span>
                  <span className="reports-panel__stat-value">{formatPrice(foodOrders.summary.billedValue)}</span>
                  <span className="reports-panel__muted">
                    {foodOrders.summary.billedCount} {foodOrders.summary.billedCount === 1 ? 'order' : 'orders'}
                  </span>
                </div>
                {/* Food ordered to a room rides on that stay's combined bill
                    rather than its own — the Room Bookings report excludes
                    it from the room total, so it needs a home here instead. */}
                {foodOrders.summary.onStayBillValue > 0 && (
                  <div className="reports-panel__stat">
                    <span className="reports-panel__stat-label">Room service</span>
                    <span className="reports-panel__stat-value">
                      {formatPrice(foodOrders.summary.onStayBillValue)}
                    </span>
                    <span className="reports-panel__muted">on a room's bill</span>
                  </div>
                )}
              </div>

              <FoodAnalytics
                analytics={analyticsOverview}
                loading={!analyticsOverview && !analyticsOverviewError}
                error={analyticsOverviewError}
                foodOrders={foodOrders}
              />

              {foodDownloadError && (
                <p className="reports-panel__hint reports-panel__hint--error">{foodDownloadError}</p>
              )}
              {foodPreviewOpen && foodPreviewUrl && (
                <ReportPreviewModal
                  title="Food orders report preview"
                  url={foodPreviewUrl}
                  onClose={() => setFoodPreviewOpen(false)}
                />
              )}

              <p className="reports-panel__section-label">Items sold</p>

              <div className="dash-card">
                {(foodOrders.byItem || []).length === 0 ? (
                  <div className="dash-state">No dishes sold in this period.</div>
                ) : (
                  <div className="dash-table-scroll">
                    <table className="dash-table">
                      <thead>
                        <tr>
                          <th>#</th>
                          <th>Item</th>
                          <th>Portion</th>
                          <th className="dash-table__num">Qty sold</th>
                          <th className="dash-table__num">Sale amount</th>
                        </tr>
                      </thead>
                      <tbody>
                        {foodOrders.byItem.map((i, n) => (
                          <tr key={`${i.kind}|${i.name}|${i.portion}`}>
                            <td>{n + 1}</td>
                            <td>{i.name}{i.kind === 'DRINK' && <small> (drink)</small>}</td>
                            <td>{i.portion || '—'}</td>
                            <td className="dash-table__num">{i.quantity}</td>
                            <td className="dash-table__num">{formatPrice(i.amount)}</td>
                          </tr>
                        ))}
                        <tr>
                          <td />
                          <td><b>Total</b></td>
                          <td />
                          <td className="dash-table__num"><b>{foodOrders.byItem.reduce((s, i) => s + i.quantity, 0)}</b></td>
                          <td className="dash-table__num"><b>{formatPrice(foodOrders.byItem.reduce((s, i) => s + i.amount, 0))}</b></td>
                        </tr>
                      </tbody>
                    </table>
                  </div>
                )}
              </div>

              <p className="reports-panel__section-label">Food orders</p>

              {foodOrders.orders.length === 0 ? (
                <div className="dash-card">
                  <div className="dash-state">No food orders in this period.</div>
                </div>
              ) : (
                <div className="dash-card">
                  <div className="dash-table-scroll">
                    <table className="dash-table">
                      <thead>
                        <tr>
                          <SortTh label="Order" sortKey="orderNumber" sort={foodOrderSort} onSort={toggleFoodOrderSort} />
                          <SortTh label="Placed" sortKey="placedAt" sort={foodOrderSort} onSort={toggleFoodOrderSort} />
                          <SortTh label="Source" sortKey="source" sort={foodOrderSort} onSort={toggleFoodOrderSort} />
                          <SortTh label="Guest" sortKey="guestName" sort={foodOrderSort} onSort={toggleFoodOrderSort} />
                          <SortTh label="Items" sortKey="itemCount" sort={foodOrderSort} onSort={toggleFoodOrderSort} />
                          <SortTh label="Status" sortKey="status" sort={foodOrderSort} onSort={toggleFoodOrderSort} />
                          <SortTh label="Bill no." sortKey="invoiceNumber" sort={foodOrderSort} onSort={toggleFoodOrderSort} />
                          <SortTh label="Amount" sortKey="subtotal" sort={foodOrderSort} onSort={toggleFoodOrderSort} />
                        </tr>
                      </thead>
                      <tbody>
                        {sortedFoodOrders.map((o) => (
                          <tr key={o.id}>
                            <td>#{o.orderNumber}</td>
                            <td>{formatTimestamp(o.placedAt)}</td>
                            <td>
                              {ORDER_SOURCE_LABEL[o.source] || o.source}
                              <br />
                              <span className="reports-panel__muted">
                                {o.roomNumber || o.tableLabel || '—'}
                              </span>
                            </td>
                            <td>{o.guestName || '—'}</td>
                            <td>{o.itemCount}</td>
                            <td>
                              <span
                                className={`badge ${o.status === 'CANCELLED' || o.voided ? 'badge--off' : 'badge--on'}`}
                              >
                                {o.voided ? 'Voided' : ORDER_STATUS_LABEL[o.status] || o.status}
                              </span>
                            </td>
                            <td>{o.invoiceNumber || '—'}</td>
                            <td>{formatPrice(o.subtotal)}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </div>
              )}
            </>
          )}
        </>
      )}
    </div>
  );
}
