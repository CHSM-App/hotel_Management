import { Fragment, useEffect, useMemo, useRef, useState } from 'react';
import PageLoader from '../../components/PageLoader';
import {
  apiGet,
  apiPost,
  apiPatch,
  apiDelete,
  apiPostForm,
  apiPatchForm,
  apiGetBlob,
  ApiError,
} from '../../lib/api';
import { getSession } from '../../lib/auth';
import { readCache, writeCache } from '../../lib/dataCache';
import { formatPrice } from './priceFormat';
import SectionTabs from './SectionTabs';
import MotionButton from '../../components/MotionButton';
import { KpiCalendar, KpiFunnel, KpiPie, KpiWave } from '../../components/KpiGlyphs';
import Req from '../../components/RequiredMark';
import VendorDirectory from './VendorDirectory';
import {
  PAYMENT_METHOD_LABEL as PAYMENT_LABEL,
  PAYMENT_METHOD_TAG_CLASS as PAYMENT_TAG_CLASS,
  PAYMENT_METHOD_OPTIONS,
  PAYMENT_REFERENCE_LABEL,
} from './paymentMethods';
import './forms.css';
import './InventoryPanel.css';
import { CountText } from './AnalyticsCharts';
import './AnalyticsCharts.css';
import './FinanceTabs.css';

const FREQUENCY_LABEL = { MONTHLY: 'Monthly', QUARTERLY: 'Quarterly', YEARLY: 'Yearly' };

// Same rule as mobileDigits/typedMobile in Bookings.jsx — duplicated rather
// than shared, but the two must agree: a vendor phone this form accepts and
// the backend's TEN_DIGITS check in expenses.schema.js rejects is a round
// trip spent on a red banner.
function typedMobile(value) {
  const digits = String(value ?? '').replace(/\D/g, '');
  const normalised =
    digits.length === 12 && digits.startsWith('91')
      ? digits.slice(2)
      : digits.length === 11 && digits.startsWith('0')
        ? digits.slice(1)
        : digits;
  return normalised.slice(0, 10);
}

// Only PARTIAL/PENDING get a tag — PAID is the default and common case, and
// flagging every row as "Paid" would just be noise next to the
// payment-method tag every row already carries.
const PAYMENT_STATUS_LABEL = { PAID: 'Paid', PARTIAL: 'Partially paid', PENDING: 'Pending' };
const PAYMENT_STATUS_TAG_CLASS = { PAID: 'inv-tag--good', PARTIAL: 'inv-tag--low', PENDING: 'inv-tag--bad' };

const paidOf = (e) => (e.amountPaid != null ? Number(e.amountPaid) : e.paymentStatus === 'PENDING' ? 0 : Number(e.amount || 0));
const dueOf = (e) => Math.max(0, Number(e.amount || 0) - paidOf(e));
const dash = (v) => (v ? formatPrice(v) : '—');

const TABLE_SORT_ACCESSORS = {
  date: (e) => (e.expenseDate ? new Date(e.expenseDate).getTime() : 0),
  voucher: (e) => Number(e.id || 0),
  paid: paidOf,
  due: dueOf,
  title: (e) => e.title || '',
  category: (e) => e.categoryName || '',
  vendor: (e) => e.vendorName || '',
  amount: (e) => Number(e.amount || 0),
  method: (e) => e.paymentMethod || '',
  status: (e) => e.paymentStatus || '',
};

// Offered as suggestions, not a fixed list — same idea as
// SUGGESTED_CATEGORIES in AssetsPanel.jsx. A category only exists once it's
// been typed or picked here and used to save an expense; there is no
// separate "manage categories" screen, same as Assets has none.
const SUGGESTED_CATEGORIES = [
  'Bank Interest',
  'F&B / Kitchen Supplies',
  'GST Payment',
  'Housekeeping & Supplies',
  'Income Tax',
  'Laundry',
  'Maintenance & Repairs',
  'Marketing',
  'Miscellaneous',
  'Rent',
  'Utilities',
];

// Offered for the Title box, alongside every title already logged. Costs that
// are entered from other pages (salaries, laundry, assets, OTA commission) are
// left out so they aren't logged twice.
const SUGGESTED_TITLES = [
  'Electricity bill',
  'Water bill',
  'Internet / Wi-Fi bill',
  'Telephone bill',
  'DTH / Cable TV',
  'LPG gas cylinder',
  'Diesel for generator',
  'Toiletries & guest amenities',
  'Cleaning supplies',
  'Kitchen groceries',
  'Vegetables & fruits',
  'Milk & dairy',
  'Drinking water cans',
  'Plumbing repair',
  'Electrical repair',
  'Painting work',
  'Pest control',
  'Property tax',
  'GST payment',
  'Building rent',
  'Advertising',
  'Printing & stationery',
];

// Titles those other pages write themselves — never offered back.
const AUTO_TITLE = /^(salary( advance)? ·|(asset purchase|repair|linen wash|laundry vendor):)/i;

// Maps a field's key in an errors object to the DOM id its input actually
// carries, then focuses and scrolls to the first one that has a message —
// same pattern as AssetsPanel/InventoryPanel's focusFirstError.
function focusFirstError(errors, fieldIds) {
  const first = Object.keys(fieldIds).find((key) => errors[key]);
  if (!first) return;
  const el = document.getElementById(fieldIds[first]);
  if (!el) return;
  el.focus({ preventScroll: true });
  el.scrollIntoView({ block: 'center', behavior: 'smooth' });
}

// The wallet in the lead tile's round badge.
function WalletIcon() {
  return (
    <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
      <path d="M19 7V4a1 1 0 0 0-1-1H5a2 2 0 0 0 0 4h15a1 1 0 0 1 1 1v4h-3a2 2 0 0 0 0 4h3a1 1 0 0 0 1-1v-2a1 1 0 0 0-1-1" />
      <path d="M3 5v14a2 2 0 0 0 2 2h15a1 1 0 0 0 1-1v-4" />
    </svg>
  );
}

function formatDate(value) {
  if (!value) return '';
  const d = new Date(value);
  if (Number.isNaN(d.getTime())) return value;
  return d.toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' });
}

function todayIso() {
  return new Date().toISOString().slice(0, 10);
}

// The due date if it has arrived, otherwise today: an expense is dated for
// when it was paid, which can't be ahead of now.
function pastOrToday(due) {
  const d = due?.slice(0, 10);
  return d && d <= todayIso() ? d : todayIso();
}

// How the due date is described for each repeat choice, so the label says
// "Monthly due date" rather than a bare "Next due date".
const DUE_UNIT = {
  MONTHLY: { label: 'Monthly', unit: 'month' },
  QUARTERLY: { label: 'Quarterly', unit: 'quarter' },
  YEARLY: { label: 'Yearly', unit: 'year' },
};


// A styled stand-in for a native <datalist> — same component as
// CategoryField in AssetsPanel.jsx, kept as its own copy here rather than a
// shared import because the two panels' forms don't share a module today
// and duplicating one small presentational component is cheaper than
// introducing a cross-panel dependency for it.
function CategoryField({ id, value, options, onChange, placeholder = 'Utilities, Repairs, Salaries…', ...inputProps }) {
  const [open, setOpen] = useState(false);
  const [active, setActive] = useState(-1);
  const boxRef = useRef(null);

  useEffect(() => {
    if (!open) return undefined;
    const onDocumentDown = (e) => {
      if (!boxRef.current?.contains(e.target)) setOpen(false);
    };
    document.addEventListener('mousedown', onDocumentDown);
    return () => document.removeEventListener('mousedown', onDocumentDown);
  }, [open]);

  const needle = value.trim().toLowerCase();
  const matches = needle ? options.filter((name) => name.toLowerCase().includes(needle)) : options;
  const activeIndex = active < matches.length ? active : -1;

  const take = (name) => {
    setOpen(false);
    onChange(name);
  };

  const onKeyDown = (e) => {
    if (e.key === 'ArrowDown' && !open) {
      setOpen(true);
      return;
    }
    if (!open || matches.length === 0) return;

    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      const step = e.key === 'ArrowDown' ? 1 : -1;
      setActive((activeIndex + step + matches.length) % matches.length);
    } else if (e.key === 'Enter' && activeIndex >= 0) {
      e.preventDefault();
      take(matches[activeIndex]);
    } else if (e.key === 'Escape') {
      setOpen(false);
    }
  };

  return (
    <div className="asset-suggest" ref={boxRef}>
      <input
        {...inputProps}
        id={id}
        value={value}
        placeholder={placeholder}
        role="combobox"
        aria-expanded={open}
        aria-controls={`${id}-suggestions`}
        aria-autocomplete="list"
        aria-activedescendant={activeIndex >= 0 ? `${id}-suggestion-${activeIndex}` : undefined}
        autoComplete="off"
        onChange={(e) => {
          onChange(e.target.value);
          setActive(-1);
        }}
        onKeyDown={onKeyDown}
        onFocus={() => setOpen(true)}
        onClick={() => setOpen(true)}
      />
      {open && matches.length > 0 && (
        <ul className="asset-suggest__list" id={`${id}-suggestions`} role="listbox">
          {matches.map((name, i) => (
            <li key={name} role="option" aria-selected={i === activeIndex} id={`${id}-suggestion-${i}`}>
              <button
                type="button"
                className={`asset-suggest__option${i === activeIndex ? ' asset-suggest__option--active' : ''}`}
                onMouseDown={(e) => {
                  e.preventDefault();
                  take(name);
                }}
                onMouseEnter={() => setActive(i)}
              >
                {name}
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

// Same shape as CategoryField, but matches across name/phone/email and hands
// back the whole vendor object on pick — same component as VendorField in
// AssetsPanel.jsx.
function VendorField({ id, value, vendors, onChange, onPick }) {
  const [open, setOpen] = useState(false);
  const [active, setActive] = useState(-1);
  const boxRef = useRef(null);

  useEffect(() => {
    if (!open) return undefined;
    const onDocumentDown = (e) => {
      if (!boxRef.current?.contains(e.target)) setOpen(false);
    };
    document.addEventListener('mousedown', onDocumentDown);
    return () => document.removeEventListener('mousedown', onDocumentDown);
  }, [open]);

  const needle = value.trim().toLowerCase();
  const matches = needle
    ? (vendors || []).filter(
        (v) =>
          v.name.toLowerCase().includes(needle) ||
          (v.phone || '').toLowerCase().includes(needle) ||
          (v.altPhone || '').toLowerCase().includes(needle) ||
          (v.email || '').toLowerCase().includes(needle)
      )
    : vendors || [];
  const activeIndex = active < matches.length ? active : -1;

  const take = (vendor) => {
    setOpen(false);
    onPick(vendor);
  };

  const onKeyDown = (e) => {
    if (e.key === 'ArrowDown' && !open) {
      setOpen(true);
      return;
    }
    if (!open || matches.length === 0) return;

    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      const step = e.key === 'ArrowDown' ? 1 : -1;
      setActive((activeIndex + step + matches.length) % matches.length);
    } else if (e.key === 'Enter' && activeIndex >= 0) {
      e.preventDefault();
      take(matches[activeIndex]);
    } else if (e.key === 'Escape') {
      setOpen(false);
    }
  };

  return (
    <div className="asset-suggest" ref={boxRef}>
      <input
        id={id}
        value={value}
        placeholder="Vendor name or phone…"
        role="combobox"
        aria-expanded={open}
        aria-controls={`${id}-suggestions`}
        aria-autocomplete="list"
        aria-activedescendant={activeIndex >= 0 ? `${id}-suggestion-${activeIndex}` : undefined}
        autoComplete="off"
        onChange={(e) => {
          onChange(e.target.value);
          setActive(-1);
        }}
        onKeyDown={onKeyDown}
        onFocus={() => setOpen(true)}
        onClick={() => setOpen(true)}
      />
      {open && matches.length > 0 && (
        <ul className="asset-suggest__list" id={`${id}-suggestions`} role="listbox">
          {matches.map((vendor, i) => (
            <li key={vendor.id} role="option" aria-selected={i === activeIndex} id={`${id}-suggestion-${i}`}>
              <button
                type="button"
                className={`asset-suggest__option${i === activeIndex ? ' asset-suggest__option--active' : ''}`}
                onMouseDown={(e) => {
                  e.preventDefault();
                  take(vendor);
                }}
                onMouseEnter={() => setActive(i)}
              >
                {vendor.name}
                {(vendor.phone || vendor.specialty) && (
                  <span className="asset-suggest__option-meta">
                    {[vendor.phone, vendor.specialty].filter(Boolean).join(' · ')}
                  </span>
                )}
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

const emptyExpenseForm = {
  categoryName: '',
  vendorId: '',
  vendorName: '',
  vendorContactPerson: '',
  vendorPhone: '',
  vendorAltPhone: '',
  vendorEmail: '',
  vendorSpecialty: '',
  title: '',
  description: '',
  amount: '',
  paymentMethod: 'CASH',
  paymentStatus: 'PAID',
  amountPaid: '',
  referenceNumber: '',
  expenseDate: todayIso(),
  // Read-only in the form itself — set from the expense on open, only used
  // to offer "View receipt" in the view-mode summary.
  hasBillDocument: false,
};

// A repeat schedule only — no amount or vendor. Those aren't known until the
// desk actually logs an occurrence (see emptyOccurrenceForm), since a
// template covers bills whose cost varies cycle to cycle (electricity) as
// often as ones that don't (rent).
const emptyTemplateForm = {
  categoryName: '',
  title: '',
  frequency: 'MONTHLY',
  nextDueDate: todayIso(),
};

const emptyVendorForm = { name: '', contactPerson: '', phone: '', altPhone: '', email: '', specialty: '', notes: '' };

// modalOnly renders the expense form pop-up and nothing else, for screens (the
// Accounts expense book) that add or open an expense without leaving.
// openExpenseId opens that expense; without it the form is blank.
export default function ExpensesPanel({ onViewReport, modalOnly = false, openExpenseId = null, onClose, fixedTab = null }) {
  const session = getSession();
  const [tabState, setTab] = useState('expenses');
  const tab = fixedTab || tabState;

  const [expenses, setExpenses] = useState(() => readCache('/expenses') || []);
  const [categories, setCategories] = useState(() => readCache('/expenses/categories') || []);
  const [vendors, setVendors] = useState(() => readCache('/expenses/vendors') || []);
  const [templates, setTemplates] = useState(() => readCache('/expenses/recurring') || []);
  const [summary, setSummary] = useState(() => readCache('/expenses/summary') || null);

  const [error, setError] = useState('');

  // Filters
  const [query, setQuery] = useState('');
  const [categoryFilter, setCategoryFilter] = useState('');
  const [paymentMethodFilter, setPaymentMethodFilter] = useState('');
  const [paymentStatusFilter, setPaymentStatusFilter] = useState('');
  const [fromDate, setFromDate] = useState('');
  const [toDate, setToDate] = useState('');
  // Date range is the least-used filter here (everything else narrows what
  // you're looking at; this narrows when) — collapsed behind a toggle so it
  // doesn't cost two field-widths on every visit, same reasoning as any
  // "advanced filters" disclosure.
  const [showDateRange, setShowDateRange] = useState(false);

  // Card vs table view, same toggle as AssetsPanel's asset register.
  const [expenseView, setExpenseView] = useState('table');
  const [tableSort, setTableSort] = useState({ key: 'date', dir: 'desc' });

  // Expense form
  const [showExpenseForm, setShowExpenseForm] = useState(modalOnly && !openExpenseId); // a new one starts open
  const [editingExpenseId, setEditingExpenseId] = useState(null);
  const [expenseForm, setExpenseForm] = useState(emptyExpenseForm);
  const [expenseBillFile, setExpenseBillFile] = useState(null);
  const [formError, setFormError] = useState('');
  const [submitting, setSubmitting] = useState(false);
  // Per-field messages, shown under the offending input rather than only in
  // the banner — same pattern as AssetsPanel/InventoryPanel, so a hand
  // doesn't have to scan the whole form to find what's missing.
  const [expenseFieldErrors, setExpenseFieldErrors] = useState({});
  // A row click opens this modal read-only — the fields show as text, not
  // inputs, and Payments stays live (adding one there is never "editing").
  // "Edit details" flips this off to turn the same modal into the form.
  // Always false for a brand-new expense, which has nothing to view yet.
  const [viewMode, setViewMode] = useState(false);
  // Saving before the categories arrive would create an existing one again.
  const [categoriesReady, setCategoriesReady] = useState(!modalOnly);
  const closeExpenseForm = () => {
    setShowExpenseForm(false);
    onClose?.();
  };

  // Payments against the expense being edited — a bill isn't always settled
  // in one go, so this is a running list, not a single field on the form.
  // Only meaningful once the expense exists (editingExpenseId is set); a
  // brand-new expense's first payment rides along with the create request
  // instead (expenseForm.paymentStatus/amountPaid below).
  const [payments, setPayments] = useState([]);
  const [newPayment, setNewPayment] = useState({ amount: '', paymentMethod: 'CASH', referenceNumber: '', paidDate: todayIso() });
  const [paymentError, setPaymentError] = useState('');
  const [addingPayment, setAddingPayment] = useState(false);

  // The receipt/bill preview, shown in its own small modal (see viewBill).
  const [billPreviewUrl, setBillPreviewUrl] = useState('');

  // Set while the expense form is open for "Log this month" rather than a
  // plain new/edit expense — routes the submit to POST
  // /expenses/recurring/:id/log instead of POST /expenses, so the template's
  // next_due_date advances along with it.
  const [loggingTemplate, setLoggingTemplate] = useState(null);

  // Template form
  const [showTemplateForm, setShowTemplateForm] = useState(false);
  const [editingTemplateId, setEditingTemplateId] = useState(null);
  const [templateForm, setTemplateForm] = useState(emptyTemplateForm);
  const [templateFieldErrors, setTemplateFieldErrors] = useState({});

  // Occurrence history — every expense a recurring template has generated
  // so far. { template, expenses } rather than just an id, so the modal's
  // own header (title, category) doesn't need a second lookup into
  // `templates` while it's open.
  const [templateHistory, setTemplateHistory] = useState(null);
  const [templateHistoryLoading, setTemplateHistoryLoading] = useState(false);

  // Vendor form
  const [showVendorForm, setShowVendorForm] = useState(false);
  const [editingVendorId, setEditingVendorId] = useState(null);
  const [vendorForm, setVendorForm] = useState(emptyVendorForm);
  const [vendorFieldErrors, setVendorFieldErrors] = useState({});

  // Tagging a category is_interest/is_tax for the P&L report — { category,
  // field ('isInterest' | 'isTax'), impact } while the confirm dialog is
  // open, showing how many expenses already on file would retroactively
  // count toward that row before the checkbox actually saves. Turning a
  // flag off needs no such warning — nothing was ever misclassified by
  // clearing a flag, so that one saves immediately.
  const [pendingCategoryTag, setPendingCategoryTag] = useState(null);
  const [categoryTagSubmitting, setCategoryTagSubmitting] = useState(false);
  const [categoryTagError, setCategoryTagError] = useState('');

  const loadExpenses = () =>
    apiGet('/expenses', { token: session?.token })
      .then((data) => setExpenses(writeCache('/expenses', data.expenses)))
      .catch((err) => setError(err instanceof ApiError ? err.message : 'Could not load expenses.'));

  const loadCategories = () =>
    apiGet('/expenses/categories', { token: session?.token })
      .then((data) => setCategories(writeCache('/expenses/categories', data.categories)))
      .catch(() => {});

  const loadVendors = () =>
    apiGet('/expenses/vendors', { token: session?.token })
      .then((data) => {
        const list = writeCache('/expenses/vendors', data.vendors);
        setVendors(list);
        return list;
      })
      .catch(() => vendors);

  const loadTemplates = () =>
    apiGet('/expenses/recurring', { token: session?.token })
      .then((data) => setTemplates(writeCache('/expenses/recurring', data.templates)))
      .catch(() => {});

  const loadSummary = () =>
    apiGet('/expenses/summary', { token: session?.token })
      .then((data) => setSummary(writeCache('/expenses/summary', data.summary)))
      .catch(() => {});

  useEffect(() => {
    if (modalOnly) return;
    loadExpenses();
    loadTemplates();
    loadCategories();
    loadVendors();
    loadSummary();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const filteredExpenses = useMemo(() => {
    const q = query.trim().toLowerCase();
    return (expenses || []).filter((e) => {
      if (categoryFilter && String(e.categoryId) !== String(categoryFilter)) return false;
      if (paymentMethodFilter && e.paymentMethod !== paymentMethodFilter) return false;
      if (paymentStatusFilter && (e.paymentStatus || 'PAID') !== paymentStatusFilter) return false;
      if (fromDate && e.expenseDate < fromDate) return false;
      if (toDate && e.expenseDate > toDate) return false;
      if (q) {
        const haystack = `${e.title} ${e.description || ''} ${e.categoryName || ''} ${e.vendorName || ''}`.toLowerCase();
        if (!haystack.includes(q)) return false;
      }
      return true;
    });
  }, [expenses, query, categoryFilter, paymentMethodFilter, paymentStatusFilter, fromDate, toDate]);

  const filteredTotal = useMemo(
    () => filteredExpenses.reduce((sum, e) => sum + Number(e.amount || 0), 0),
    [filteredExpenses]
  );
  const filteredPaid = useMemo(() => filteredExpenses.reduce((sum, e) => sum + paidOf(e), 0), [filteredExpenses]);

  const sortedExpenses = useMemo(() => {
    if (!tableSort.key) return filteredExpenses;
    const accessor = TABLE_SORT_ACCESSORS[tableSort.key];
    if (!accessor) return filteredExpenses;
    const dir = tableSort.dir === 'desc' ? -1 : 1;
    return [...filteredExpenses].sort((a, b) => {
      const av = accessor(a);
      const bv = accessor(b);
      if (typeof av === 'number' && typeof bv === 'number') return (av - bv) * dir;
      return String(av).localeCompare(String(bv)) * dir;
    });
  }, [filteredExpenses, tableSort]);

  // Day headers only make sense while rows are in date order.
  const groupByDay = tableSort.key === 'date' || !tableSort.key;
  const dayTotals = useMemo(() => {
    const t = {};
    for (const e of filteredExpenses) {
      const d = e.expenseDate?.slice(0, 10);
      const x = (t[d] ||= { count: 0, amount: 0, paid: 0, due: 0 });
      x.count += 1;
      x.amount += Number(e.amount || 0);
      x.paid += paidOf(e);
      x.due += dueOf(e);
    }
    return t;
  }, [filteredExpenses]);

  const toggleTableSort = (key) => {
    setTableSort((prev) => {
      if (prev.key !== key) return { key, dir: 'asc' };
      if (prev.dir === 'asc') return { key, dir: 'desc' };
      return { key: null, dir: 'asc' };
    });
  };


  // Only categories an expense is actually filed under — same reasoning as
  // categoryFilterOptions in AssetsPanel.jsx: a category picked while trying
  // out the combobox but never used has no reason to clutter this filter.
  const categoriesWithSpend = useMemo(() => {
    const usedIds = new Set((expenses || []).map((e) => e.categoryId));
    return (categories || []).filter((c) => usedIds.has(c.id));
  }, [categories, expenses]);

  const categoryOptions = useMemo(
    () => [...new Set([...categories.map((c) => c.name), ...SUGGESTED_CATEGORIES])]
      // Filed by the Staff Salaries ledger itself, so never offered here.
      .filter((c) => c !== 'Staff Salaries')
      .sort((a, b) => a.localeCompare(b)),
    [categories]
  );

  const titleOptions = useMemo(() => {
    const byKey = new Map();
    for (const title of [...SUGGESTED_TITLES, ...expenses.map((e) => e.title).filter((t) => t && !AUTO_TITLE.test(t))]) {
      if (!byKey.has(title.toLowerCase())) byKey.set(title.toLowerCase(), title);
    }
    return [...byKey.values()].sort((a, b) => a.localeCompare(b));
  }, [expenses]);

  // Resolves the typed category name to an id, creating the category first
  // if nothing on file matches it — same as resolveCategoryId in
  // AssetsPanel.jsx. The expense/recurring forms are the only place a
  // category gets named.
  const resolveCategoryId = async (name) => {
    const trimmed = name.trim();
    const existing = categories.find((c) => c.name.toLowerCase() === trimmed.toLowerCase());
    if (existing) return existing.id;

    const created = await apiPost('/expenses/categories', { name: trimmed }, { token: session?.token });
    await loadCategories();
    return created.category.id;
  };

  // Same idea as resolveCategoryId: a vendor picked from the suggestion list
  // already has an id (form.vendorId), so this only reaches the network for
  // a name typed fresh.
  const resolveVendorId = async (form) => {
    const trimmed = form.vendorName.trim();
    if (!trimmed) return null;

    const details = {
      contactPerson: form.vendorContactPerson.trim(),
      phone: form.vendorPhone,
      altPhone: form.vendorAltPhone,
      email: form.vendorEmail.trim(),
      specialty: form.vendorSpecialty.trim(),
    };
    const existing = (vendors || []).find((v) =>
      form.vendorId ? v.id === Number(form.vendorId) : v.name.toLowerCase() === trimmed.toLowerCase()
    );
    if (!existing) {
      if (form.vendorId) return Number(form.vendorId);
      const created = await apiPost('/expenses/vendors', { name: trimmed, ...details }, { token: session?.token });
      await loadVendors();
      return created.vendor.id;
    }

    // A picked vendor's boxes are their record, so clearing one clears it. A
    // name only typed never filled the boxes, so blanks mean "no change". All
    // blank is also left alone: it is what a failed lookup looks like.
    const anyTyped = Object.values(details).some(Boolean);
    const next = Object.fromEntries(
      Object.entries(details).map(([key, value]) => [key, form.vendorId || value ? value : existing[key] || ''])
    );
    if (anyTyped && Object.entries(next).some(([key, value]) => value !== (existing[key] || ''))) {
      // PATCH replaces the whole record, so notes go back as they were.
      await apiPatch(
        `/expenses/vendors/${existing.id}`,
        { name: existing.name, notes: existing.notes || '', ...next },
        { token: session?.token }
      );
      await loadVendors();
    }
    return existing.id;
  };

  // ---------------------------------------------------------------------
  // Expense form
  // ---------------------------------------------------------------------

  const loadPayments = (expenseId) =>
    apiGet(`/expenses/${expenseId}/payments`, { token: session?.token })
      .then((data) => setPayments(data.payments))
      .catch(() => setPayments([]));

  // mode 'view' opens read-only (a row click); 'edit' opens the form
  // straight away (the RowMenu's "Edit expense", or "Edit details" from
  // inside the view). Always 'edit' for a brand-new expense.
  const openExpenseForm = async (expense, mode = 'edit') => {
    setFormError('');
    setExpenseFieldErrors({});
    setPaymentError('');
    setExpenseBillFile(null);
    setNewPayment({ amount: '', paymentMethod: 'CASH', referenceNumber: '', paidDate: todayIso() });
    setViewMode(expense ? mode === 'view' : false);
    setLoggingTemplate(null);
    if (expense) {
      setEditingExpenseId(expense.id);
      // The expense's own vendor summary (name only) doesn't carry contact
      // details, so they're looked up from the loaded vendor list — same
      // fix as AssetsPanel's openAssetForm. Refreshed here rather than
      // trusting whatever was cached on mount: a vendor's phone/contact
      // person edited from the Assets tab (dbo.vendors is shared) wouldn't
      // otherwise show up here until something else happened to reload it.
      const freshVendors = await loadVendors();
      const vendor = expense.vendorId ? (freshVendors || []).find((v) => v.id === expense.vendorId) : null;
      setExpenseForm({
        categoryName: expense.categoryName || '',
        vendorId: expense.vendorId ? String(expense.vendorId) : '',
        vendorName: expense.vendorName || '',
        vendorContactPerson: vendor?.contactPerson || '',
        vendorPhone: vendor?.phone || '',
        vendorAltPhone: vendor?.altPhone || '',
        vendorEmail: vendor?.email || '',
        vendorSpecialty: vendor?.specialty || '',
        title: expense.title,
        description: expense.description || '',
        amount: String(expense.amount),
        paymentMethod: expense.paymentMethod,
        paymentStatus: expense.paymentStatus || 'PAID',
        amountPaid: expense.amountPaid != null ? String(expense.amountPaid) : '',
        referenceNumber: '',
        expenseDate: expense.expenseDate?.slice(0, 10) || todayIso(),
        hasBillDocument: !!expense.hasBillDocument,
      });
      loadPayments(expense.id);
    } else {
      setEditingExpenseId(null);
      setExpenseForm(emptyExpenseForm);
      setPayments([]);
    }
    setShowExpenseForm(true);
  };

  useEffect(() => {
    if (!modalOnly) return;
    loadCategories().finally(() => setCategoriesReady(true));
    loadVendors();
    loadExpenses(); // past titles for the Title suggestions
    if (!openExpenseId) return;
    apiGet(`/expenses/${openExpenseId}`, { token: session?.token })
      .then((data) => openExpenseForm(data.expense, 'view'))
      .catch((err) => setError(err instanceof ApiError ? err.message : 'Could not open that expense.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // "Log this month" — opens the same expense form pre-filled from the
  // template (category, title, the due date unless that is still ahead — the
  // expense date is when it was paid, so never later than today), amount left blank for the
  // desk to type. Submitting posts to /expenses/recurring/:id/log instead
  // of the plain create endpoint, which is what actually advances the
  // template's next_due_date.
  const openOccurrenceForm = (template) => {
    setFormError('');
    setPaymentError('');
    setExpenseBillFile(null);
    setNewPayment({ amount: '', paymentMethod: 'CASH', referenceNumber: '', paidDate: todayIso() });
    setViewMode(false);
    setEditingExpenseId(null);
    setLoggingTemplate(template);
    setExpenseForm({
      ...emptyExpenseForm,
      categoryName: template.categoryName || '',
      title: template.title,
      expenseDate: pastOrToday(template.nextDueDate),
    });
    setPayments([]);
    setShowExpenseForm(true);
  };

  // A bill can be settled in more than one payment, so once the expense
  // exists this is the way new money against it gets logged — not by
  // re-editing amountPaid, which only ever seeds the first payment at
  // creation. Refreshes the expense list too, since the row's own
  // paymentStatus/amountPaid change with every payment.
  const handleAddPayment = async (e) => {
    e.preventDefault();
    if (!newPayment.amount || Number(newPayment.amount) <= 0) return setPaymentError('Enter a valid amount.');
    if (!newPayment.paidDate) return setPaymentError('Enter when this was paid.');

    setAddingPayment(true);
    setPaymentError('');
    try {
      const { expense } = await apiPost(`/expenses/${editingExpenseId}/payments`, newPayment, { token: session?.token });
      setExpenseForm((f) => ({ ...f, amountPaid: String(expense.amountPaid), paymentStatus: expense.paymentStatus }));
      setNewPayment({ amount: '', paymentMethod: 'CASH', referenceNumber: '', paidDate: todayIso() });
      await Promise.all([loadPayments(editingExpenseId), loadExpenses(), loadSummary()]);
    } catch (err) {
      setPaymentError(err instanceof ApiError ? err.message : 'Could not add that payment.');
    } finally {
      setAddingPayment(false);
    }
  };

  const handleDeletePayment = async (payment) => {
    if (!window.confirm(`Remove this ₹${payment.amount} payment?`)) return;
    try {
      const { expense } = await apiDelete(`/expenses/${editingExpenseId}/payments/${payment.id}`, { token: session?.token });
      setExpenseForm((f) => ({ ...f, amountPaid: String(expense.amountPaid), paymentStatus: expense.paymentStatus }));
      await Promise.all([loadPayments(editingExpenseId), loadExpenses(), loadSummary()]);
    } catch (err) {
      setPaymentError(err instanceof ApiError ? err.message : 'Could not remove that payment.');
    }
  };

  const handleExpenseSubmit = async (e) => {
    e.preventDefault();
    const errors = {};
    if (!expenseForm.title.trim()) errors.title = 'Give this expense a title.';
    if (!expenseForm.categoryName.trim()) errors.categoryName = 'Enter or choose a category.';
    if (!expenseForm.amount || Number(expenseForm.amount) < 0) errors.amount = 'Enter a valid amount.';
    if (!expenseForm.expenseDate) errors.expenseDate = 'Enter the expense date.';
    else if (expenseForm.expenseDate > todayIso()) errors.expenseDate = 'Expense date cannot be in the future.';
    if (expenseForm.vendorPhone && !/^[6-9]\d{9}$/.test(expenseForm.vendorPhone)) {
      errors.vendorPhone = 'Enter a valid 10-digit mobile number.';
    }
    if (expenseForm.vendorAltPhone && !/^[6-9]\d{9}$/.test(expenseForm.vendorAltPhone)) {
      errors.vendorAltPhone = 'Enter a valid 10-digit mobile number.';
    }
    setExpenseFieldErrors(errors);
    if (Object.keys(errors).length > 0) {
      focusFirstError(errors, {
        title: 'expenseTitle',
        categoryName: 'expenseCategory',
        amount: 'expenseAmount',
        expenseDate: 'expenseDate',
        vendorPhone: 'expenseVendorPhone',
        vendorAltPhone: 'expenseVendorAltPhone',
      });
      return;
    }

    setSubmitting(true);
    setFormError('');
    try {
      const categoryId = await resolveCategoryId(expenseForm.categoryName);
      const vendorId = await resolveVendorId(expenseForm);
      const payload = {
        categoryId,
        vendorId: vendorId ?? '',
        title: expenseForm.title,
        description: expenseForm.description,
        amount: expenseForm.amount,
        paymentMethod: expenseForm.paymentMethod,
        paymentStatus: expenseForm.paymentStatus,
        amountPaid: expenseForm.paymentStatus === 'PARTIAL' ? expenseForm.amountPaid : '',
        referenceNumber: expenseForm.paymentStatus !== 'PENDING' ? expenseForm.referenceNumber : '',
        expenseDate: expenseForm.expenseDate,
      };

      const logUrl = loggingTemplate ? `/expenses/recurring/${loggingTemplate.id}/log` : null;

      if (expenseBillFile) {
        const fd = new FormData();
        Object.entries(payload).forEach(([key, value]) => fd.append(key, value));
        fd.append('billDocument', expenseBillFile);
        if (editingExpenseId) {
          await apiPatchForm(`/expenses/${editingExpenseId}`, fd, { token: session?.token });
        } else {
          await apiPostForm(logUrl || '/expenses', fd, { token: session?.token });
        }
      } else if (editingExpenseId) {
        await apiPatch(`/expenses/${editingExpenseId}`, payload, { token: session?.token });
      } else {
        await apiPost(logUrl || '/expenses', payload, { token: session?.token });
      }
      closeExpenseForm();
      setLoggingTemplate(null);
      await Promise.all([loadExpenses(), loadSummary(), ...(logUrl ? [loadTemplates()] : [])]);
    } catch (err) {
      setFormError(err instanceof ApiError ? err.message : 'Could not save this expense.');
    } finally {
      setSubmitting(false);
    }
  };

  const deleteExpense = async (expense) => {
    if (!window.confirm(`Delete "${expense.title}"? This can't be undone.`)) return;
    try {
      await apiDelete(`/expenses/${expense.id}`, { token: session?.token });
      if (showExpenseForm) closeExpenseForm();
      await Promise.all([loadExpenses(), loadSummary()]);
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not delete that expense.');
    }
  };

  // Shown inline in a small modal (see billPreviewUrl below) rather than a
  // new tab — a document view leaving a blank/loading tab behind every time
  // it's opened is worse than a modal over the page it was opened from.
  const viewBill = async (expense) => {
    try {
      const blob = await apiGetBlob(`/expenses/${expense.id}/bill`, { token: session?.token });
      setBillPreviewUrl((prev) => {
        if (prev) URL.revokeObjectURL(prev);
        return URL.createObjectURL(blob);
      });
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not open that receipt.');
    }
  };

  const closeBillPreview = () => {
    setBillPreviewUrl((prev) => {
      if (prev) URL.revokeObjectURL(prev);
      return '';
    });
  };

  // ---------------------------------------------------------------------
  // Recurring templates
  // ---------------------------------------------------------------------

  const openTemplateForm = (template) => {
    if (template) {
      setEditingTemplateId(template.id);
      setTemplateForm({
        categoryName: template.categoryName || '',
        title: template.title,
        frequency: template.frequency,
        nextDueDate: template.nextDueDate?.slice(0, 10) || todayIso(),
      });
    } else {
      setEditingTemplateId(null);
      setTemplateForm(emptyTemplateForm);
    }
    setFormError('');
    setTemplateFieldErrors({});
    setShowTemplateForm(true);
  };

  const handleTemplateSubmit = async (e) => {
    e.preventDefault();
    if (!templateForm.categoryName.trim()) return setFormError('Enter or choose a category.');
    if (!templateForm.title.trim()) return setFormError('Give this recurring expense a title.');
    if (!templateForm.nextDueDate) return setFormError('Enter the next due date.');

    setSubmitting(true);
    setFormError('');
    try {
      const categoryId = await resolveCategoryId(templateForm.categoryName);
      const payload = {
        categoryId,
        title: templateForm.title,
        frequency: templateForm.frequency,
        nextDueDate: templateForm.nextDueDate,
      };

      if (editingTemplateId) {
        await apiPatch(`/expenses/recurring/${editingTemplateId}`, payload, { token: session?.token });
      } else {
        await apiPost('/expenses/recurring', payload, { token: session?.token });
      }
      setShowTemplateForm(false);
      await loadTemplates();
    } catch (err) {
      setFormError(err instanceof ApiError ? err.message : 'Could not save this recurring expense.');
    } finally {
      setSubmitting(false);
    }
  };

  const toggleTemplateActive = async (template) => {
    try {
      await apiPatch(`/expenses/recurring/${template.id}`, { isActive: !template.isActive }, { token: session?.token });
      await loadTemplates();
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not update that recurring expense.');
    }
  };

  // Every expense this template has generated, newest first — how a
  // variable-amount recurring bill (electricity, sometimes salaries) gets
  // reviewed against past cycles, and the way into each occurrence's own
  // Payments section to record what was actually paid.
  const openTemplateHistory = async (template) => {
    setTemplateHistory({ template, expenses: [] });
    setTemplateHistoryLoading(true);
    try {
      const data = await apiGet(`/expenses?recurringTemplateId=${template.id}`, { token: session?.token });
      setTemplateHistory({ template, expenses: data.expenses });
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not load this recurring expense’s history.');
    } finally {
      setTemplateHistoryLoading(false);
    }
  };

  // ---------------------------------------------------------------------
  // Vendors
  // ---------------------------------------------------------------------

  const openVendorForm = (vendor) => {
    setFormError('');
    if (vendor) {
      setEditingVendorId(vendor.id);
      setVendorForm({
        name: vendor.name,
        contactPerson: vendor.contactPerson || '',
        phone: vendor.phone || '',
        altPhone: vendor.altPhone || '',
        email: vendor.email || '',
        specialty: vendor.specialty || '',
        notes: vendor.notes || '',
      });
    } else {
      setEditingVendorId(null);
      setVendorForm(emptyVendorForm);
    }
    setVendorFieldErrors({});
    setShowVendorForm(true);
  };

  const deleteVendor = async (vendor) => {
    try {
      await apiDelete(`/expenses/vendors/${vendor.id}`, { token: session?.token });
      await loadVendors();
      setError('');
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not delete that vendor.');
    }
  };

  const handleVendorSubmit = async (e) => {
    e.preventDefault();
    const errors = {};
    if (!vendorForm.name.trim()) errors.name = 'Shop / business name is required.';
    if (vendorForm.phone && !/^[6-9]\d{9}$/.test(vendorForm.phone)) {
      errors.phone = 'Enter a valid 10-digit mobile number.';
    } else if (vendorForm.phone) {
      const clash = (vendors || []).find(
        (v) => v.id !== editingVendorId && (v.phone || '') === vendorForm.phone
      );
      if (clash) errors.phone = `This number is already used by vendor "${clash.name}".`;
    }
    if (vendorForm.altPhone && !/^[6-9]\d{9}$/.test(vendorForm.altPhone)) {
      errors.altPhone = 'Enter a valid 10-digit mobile number.';
    } else if (vendorForm.altPhone) {
      if (vendorForm.altPhone === vendorForm.phone) {
        errors.altPhone = 'Alternate number is the same as the primary number.';
      } else {
        const clash = (vendors || []).find(
          (v) =>
            v.id !== editingVendorId &&
            ((v.phone || '') === vendorForm.altPhone || (v.altPhone || '') === vendorForm.altPhone)
        );
        if (clash) errors.altPhone = `This number is already used by vendor "${clash.name}".`;
      }
    }
    setVendorFieldErrors(errors);
    if (Object.keys(errors).length > 0) {
      focusFirstError(errors, { name: 'expVendorName', phone: 'expVendorPhone', altPhone: 'expVendorAltPhone' });
      return;
    }
    setSubmitting(true);
    setFormError('');
    try {
      if (editingVendorId) {
        await apiPatch(`/expenses/vendors/${editingVendorId}`, vendorForm, { token: session?.token });
      } else {
        await apiPost('/expenses/vendors', vendorForm, { token: session?.token });
      }
      setShowVendorForm(false);
      await loadVendors();
    } catch (err) {
      setFormError(err instanceof ApiError ? err.message : 'Could not save this vendor.');
    } finally {
      setSubmitting(false);
    }
  };

  // ---------------------------------------------------------------------
  // Categories — is_interest/is_tax tagging for the P&L report
  // ---------------------------------------------------------------------

  // Turning a flag ON asks first (see pendingCategoryTag above); turning it
  // OFF just saves — clearing a flag can't misclassify anything.
  const toggleCategoryFlag = async (category, field) => {
    const turningOn = !category[field];
    if (!turningOn) {
      try {
        await apiPatch(`/expenses/categories/${category.id}`, { [field]: false }, { token: session?.token });
        await loadCategories();
      } catch (err) {
        setError(err instanceof ApiError ? err.message : 'Could not update that category.');
      }
      return;
    }

    setCategoryTagError('');
    setPendingCategoryTag({ category, field, impact: null });
    try {
      const data = await apiGet(`/expenses/categories/${category.id}/tag-impact`, { token: session?.token });
      setPendingCategoryTag({ category, field, impact: data.impact });
    } catch (err) {
      setCategoryTagError(err instanceof ApiError ? err.message : 'Could not check this category’s expenses.');
    }
  };

  const confirmCategoryTag = async () => {
    if (!pendingCategoryTag) return;
    const { category, field } = pendingCategoryTag;
    setCategoryTagSubmitting(true);
    setCategoryTagError('');
    try {
      await apiPatch(`/expenses/categories/${category.id}`, { [field]: true }, { token: session?.token });
      setPendingCategoryTag(null);
      await loadCategories();
    } catch (err) {
      setCategoryTagError(err instanceof ApiError ? err.message : 'Could not tag that category.');
    } finally {
      setCategoryTagSubmitting(false);
    }
  };

  const tabs = [
    { id: 'expenses', name: 'Expenses', count: expenses.length },
    { id: 'recurring', name: 'Recurring', count: templates.length },
    { id: 'vendors', name: 'Vendors', count: vendors.length },
    { id: 'categories', name: 'Categories', count: categories.length },
  ];

  return (
    <div>
      {modalOnly && error && (
        <div className="glass-backdrop inv-panel__backdrop" style={{ zIndex: 1000 }}>
          <div className="glass-panel inv-panel__modal" role="alertdialog" aria-modal="true">
            <div className="form-banner form-banner--error">{error}</div>
            <button type="button" className="btn-secondary" onClick={() => (showExpenseForm ? setError('') : onClose?.())}>
              Close
            </button>
          </div>
        </div>
      )}

      {!modalOnly && (
        <>
      {error && <div className="form-banner form-banner--error">{error}</div>}

      {!fixedTab && (
      <div className="finance-tabs-row">
        <div className="finance-tabs">
          <SectionTabs ariaLabel="Expenses sections" activeId={tab} onChange={setTab} tabs={tabs} />
        </div>
        <MotionButton type="button" className="btn-secondary" onClick={onViewReport}>
          View Report
        </MotionButton>
      </div>
      )}

      {tab === 'expenses' && (
        <div>
          {summary && (
            <>
              <div className="kpi-row" style={{ marginBottom: 16 }}>
                <div className="kpi-card kpi-card--primary kpi-card--royal kpi-card--icon">
                  <div className="kpi-card__top">
                    <span className="kpi-card__badge" aria-hidden="true">
                      <WalletIcon />
                    </span>
                    <div className="kpi-card__main">
                      <span className="kpi-label">Spent this year</span>
                      <span className="kpi-value"><CountText value={formatPrice(summary.byMonth.reduce((s, m) => s + m.total, 0))} /></span>
                    </div>
                  </div>
                  <span className="kpi-sub">Across every category and vendor</span>
                </div>
                <div className="kpi-card kpi-card--tone">
                  <KpiWave />
                  <span className="kpi-card__badge" aria-hidden="true">
                    <KpiCalendar />
                  </span>
                  <div className="kpi-card__main">
                    <span className="kpi-label">This month</span>
                    <span className="kpi-value"><CountText value={formatPrice(summary.byMonth.find((m) => m.month === new Date().getMonth() + 1)?.total || 0)} /></span>
                    <span className="kpi-sub">{new Date().toLocaleDateString('en-IN', { month: 'long' })} so far</span>
                  </div>
                </div>
                <div className="kpi-card kpi-card--tone">
                  <KpiWave />
                  <span className="kpi-card__badge" aria-hidden="true">
                    <KpiPie />
                  </span>
                  <div className="kpi-card__main">
                    <span className="kpi-label">Top category</span>
                    <span className="kpi-value kpi-value--name">{summary.byCategory[0]?.categoryName || '—'}</span>
                    <span className={`kpi-sub${summary.byCategory[0] ? ' kpi-sub--amount' : ''}`}>{summary.byCategory[0] ? formatPrice(summary.byCategory[0].total) : 'No expenses logged yet'}</span>
                  </div>
                </div>
                <div className="kpi-card kpi-card--tone">
                  <KpiWave />
                  <span className="kpi-card__badge" aria-hidden="true">
                    <KpiFunnel />
                  </span>
                  <div className="kpi-card__main">
                    <span className="kpi-label">Filtered total</span>
                    <span className="kpi-value"><CountText value={formatPrice(filteredTotal)} /></span>
                    <span className="kpi-sub">{filteredExpenses.length} expense{filteredExpenses.length === 1 ? '' : 's'} in view</span>
                  </div>
                </div>
              </div>

            </>
          )}

          <div className="inv-bar">
            <div className="inv-bar__row asset-toolbar-row">
              <div className="asset-toolbar-row__filters">
                <div className="inv-search">
                  <span className="inv-search__icon" />
                  <input placeholder="Search expenses…" value={query} onChange={(e) => setQuery(e.target.value)} />
                </div>
                {categoriesWithSpend.length > 0 && (
                  <select
                    className="asset-category-filter"
                    value={categoryFilter}
                    onChange={(e) => setCategoryFilter(e.target.value)}
                    aria-label="Filter by category"
                  >
                    <option value="">All categories</option>
                    {categoriesWithSpend.map((c) => (
                      <option key={c.id} value={c.id}>{c.name}</option>
                    ))}
                  </select>
                )}
                <select
                  className="asset-category-filter"
                  value={paymentMethodFilter}
                  onChange={(e) => setPaymentMethodFilter(e.target.value)}
                  aria-label="Filter by paid via"
                >
                  <option value="">All payment methods</option>
                  {PAYMENT_METHOD_OPTIONS.map(([key, label]) => (
                    <option key={key} value={key}>{label}</option>
                  ))}
                </select>
                <select
                  className="asset-category-filter"
                  value={paymentStatusFilter}
                  onChange={(e) => setPaymentStatusFilter(e.target.value)}
                  aria-label="Filter by payment status"
                >
                  <option value="">All payment statuses</option>
                  {Object.entries(PAYMENT_STATUS_LABEL).map(([key, label]) => (
                    <option key={key} value={key}>{label}</option>
                  ))}
                </select>
                {showDateRange ? (
                  <div className="asset-toolbar-row__date-pair">
                    <input
                      type="date"
                      value={fromDate}
                      max={toDate || undefined}
                      onChange={(e) => setFromDate(e.target.value)}
                      aria-label="From date"
                    />
                    <input
                      type="date"
                      value={toDate}
                      min={fromDate || undefined}
                      onChange={(e) => setToDate(e.target.value)}
                      aria-label="To date"
                    />
                  </div>
                ) : (
                  <button type="button" className="inv-linkbtn" onClick={() => setShowDateRange(true)}>
                    + Date range
                  </button>
                )}
                {(query || categoryFilter || paymentMethodFilter || paymentStatusFilter || fromDate || toDate) && (
                  <button
                    type="button"
                    className="inv-linkbtn"
                    onClick={() => {
                      setQuery('');
                      setCategoryFilter('');
                      setPaymentMethodFilter('');
                      setPaymentStatusFilter('');
                      setFromDate('');
                      setToDate('');
                      setShowDateRange(false);
                    }}
                  >
                    Clear filters
                  </button>
                )}
              </div>
              <div className="asset-toolbar-row__end">
                <div className="toggle-group asset-view-toggle" role="group" aria-label="Expense list view">
                  <button
                    type="button"
                    className="asset-view-toggle__btn"
                    aria-pressed={expenseView === 'cards'}
                    aria-label="Cards view"
                    title="Cards view"
                    onClick={() => setExpenseView('cards')}
                  >
                    <svg viewBox="0 0 20 20" width="16" height="16" fill="none" aria-hidden="true">
                      <rect x="2.5" y="2.5" width="6.5" height="6.5" rx="1.4" stroke="currentColor" strokeWidth="1.6" />
                      <rect x="11" y="2.5" width="6.5" height="6.5" rx="1.4" stroke="currentColor" strokeWidth="1.6" />
                      <rect x="2.5" y="11" width="6.5" height="6.5" rx="1.4" stroke="currentColor" strokeWidth="1.6" />
                      <rect x="11" y="11" width="6.5" height="6.5" rx="1.4" stroke="currentColor" strokeWidth="1.6" />
                    </svg>
                  </button>
                  <button
                    type="button"
                    className="asset-view-toggle__btn"
                    aria-pressed={expenseView === 'table'}
                    aria-label="Table view"
                    title="Table view"
                    onClick={() => setExpenseView('table')}
                  >
                    <svg viewBox="0 0 20 20" width="16" height="16" fill="none" aria-hidden="true">
                      <rect x="2.5" y="3.5" width="15" height="13" rx="1.4" stroke="currentColor" strokeWidth="1.6" />
                      <line x1="2.5" y1="8" x2="17.5" y2="8" stroke="currentColor" strokeWidth="1.6" />
                      <line x1="2.5" y1="12.3" x2="17.5" y2="12.3" stroke="currentColor" strokeWidth="1.6" />
                      <line x1="7.3" y1="3.5" x2="7.3" y2="16.5" stroke="currentColor" strokeWidth="1.6" />
                    </svg>
                  </button>
                </div>
                <MotionButton type="button" className="btn-accent btn-sheen" onClick={() => openExpenseForm(null)}>
                  + New expense
                </MotionButton>
              </div>
            </div>
          </div>

          {filteredExpenses.length === 0 ? (
            <p className="inv-panel__hint">
              {expenses.length === 0
                ? 'Nothing logged yet. Log the first bill — electricity, salaries, a repair — and it starts showing up here.'
                : 'No expense matches these filters.'}
            </p>
          ) : expenseView === 'table' ? (
            <div className="asset-table-wrap exp-sticky">
              <table className="asset-table finance-table">
                <thead>
                  <tr>
                    {[
                      ['voucher', 'Voucher'],
                      ['vendor', 'Vendor'],
                      ['category', 'Category'],
                      ['title', 'Details'],
                      ['method', 'Mode'],
                      ['status', 'Status'],
                      ['amount', 'Amount', true],
                      ['paid', 'Paid', true],
                      ['due', 'Due', true],
                    ].map(([key, label, right]) => (
                      <th key={key} className={right ? 'exp-num' : ''}>
                        <button
                          type="button"
                          className="asset-table__sort-btn"
                          aria-sort={tableSort.key === key ? (tableSort.dir === 'desc' ? 'descending' : 'ascending') : 'none'}
                          onClick={() => toggleTableSort(key)}
                        >
                          {label}
                          <span className="asset-table__sort-icon" aria-hidden="true">
                            {tableSort.key === key ? (tableSort.dir === 'desc' ? '▼' : '▲') : '⇅'}
                          </span>
                        </button>
                      </th>
                    ))}
                  </tr>
                </thead>
                <tbody>
                  {sortedExpenses.map((expense, i) => (
                    <Fragment key={expense.id}>
                    {groupByDay && expense.expenseDate?.slice(0, 10) !== sortedExpenses[i - 1]?.expenseDate?.slice(0, 10) && (
                      <tr className="exp-day">
                        {(() => {
                          const d = dayTotals[expense.expenseDate?.slice(0, 10)];
                          return (
                            <>
                              <td>{formatDate(expense.expenseDate)}</td>
                              <td colSpan={5} className="exp-day__count">{d.count} {d.count === 1 ? 'entry' : 'entries'}</td>
                              <td className="exp-num">{formatPrice(d.amount)}</td>
                              <td className="exp-num">{formatPrice(d.paid)}</td>
                              <td className="exp-num">{dash(d.due)}</td>
                            </>
                          );
                        })()}
                      </tr>
                    )}
                    <tr onClick={() => openExpenseForm(expense, 'view')}>
                      <td className="asset-table__name">EXP-{expense.id}</td>
                      <td className={expense.vendorName ? '' : 'asset-table__muted'}>{expense.vendorName || '—'}</td>
                      <td>{expense.categoryName}</td>
                      <td>
                        {expense.title}
                        {expense.description && (
                          <div className="asset-table__muted" style={{ fontSize: 12 }}>{expense.description}</div>
                        )}
                      </td>
                      <td>{expense.paymentStatus !== 'PENDING' ? PAYMENT_LABEL[expense.paymentMethod] : ''}</td>
                      <td>
                        <span className={`inv-tag ${PAYMENT_STATUS_TAG_CLASS[expense.paymentStatus]}`}>
                          {PAYMENT_STATUS_LABEL[expense.paymentStatus]}
                        </span>
                      </td>
                      <td className="asset-table__mono exp-num">{formatPrice(expense.amount)}</td>
                      <td className="asset-table__mono exp-num">{dash(paidOf(expense))}</td>
                      <td className="asset-table__mono exp-num">{dash(dueOf(expense))}</td>
                    </tr>
                    </Fragment>
                  ))}
                </tbody>
                <tfoot>
                  <tr>
                    <td colSpan={6}>Total · {filteredExpenses.length} expense{filteredExpenses.length === 1 ? '' : 's'}</td>
                    <td className="asset-table__mono exp-num">{formatPrice(filteredTotal)}</td>
                    <td className="asset-table__mono exp-num">{formatPrice(filteredPaid)}</td>
                    <td className="asset-table__mono exp-num">{dash(filteredTotal - filteredPaid)}</td>
                  </tr>
                </tfoot>
              </table>
            </div>
          ) : (
            <ul className="inv-list">
              {sortedExpenses.map((expense) => (
                <li key={expense.id} className="inv-item">
                  <div className="inv-item__body" onClick={() => openExpenseForm(expense, 'view')} style={{ cursor: 'pointer' }}>
                    <div className="inv-item__name">
                      {expense.title}
                      <span className="inv-tag">{expense.categoryName}</span>
                      {expense.paymentStatus !== 'PENDING' && (
                        <span className={`inv-tag ${PAYMENT_TAG_CLASS[expense.paymentMethod]}`}>
                          {PAYMENT_LABEL[expense.paymentMethod]}
                        </span>
                      )}
                      {expense.paymentStatus !== 'PAID' && (
                        <span className={`inv-tag ${PAYMENT_STATUS_TAG_CLASS[expense.paymentStatus]}`}>
                          {PAYMENT_STATUS_LABEL[expense.paymentStatus]}
                        </span>
                      )}
                    </div>
                    <div className="inv-item__meta">
                      {formatDate(expense.expenseDate)} · {formatPrice(expense.amount)}
                      {expense.vendorName && ` · ${expense.vendorName}`}
                      {expense.description && ` · ${expense.description}`}
                    </div>
                  </div>
                  <div className="inv-item__actions">
                    {expense.hasBillDocument && (
                      <button type="button" className="inv-linkbtn" onClick={() => viewBill(expense)}>
                        Receipt
                      </button>
                    )}
                    <button type="button" className="btn-danger inc-delete-btn" onClick={() => deleteExpense(expense)}>
                      Delete
                    </button>
                  </div>
                </li>
              ))}
            </ul>
          )}
        </div>
      )}

      {tab === 'recurring' && (
        <div>
          <div className="inv-bar">
            <div className="inv-bar__row">
              <div />
              <div className="inv-bar__actions">
                <button type="button" className="btn-accent" onClick={() => openTemplateForm(null)}>
                  + New recurring expense
                </button>
              </div>
            </div>
          </div>

          {(templates || []).length === 0 ? (
            <p className="inv-panel__hint">
              No recurring expenses set up. Add rent, electricity or any other bill that repeats on a schedule — "Log
              this month" records each occurrence by hand, with its own amount and vendor, once it's actually due.
            </p>
          ) : (
            <ul className="inv-list">
              {templates.map((template) => {
                const daysUntilDue = template.nextDueDate
                  ? Math.ceil((new Date(template.nextDueDate) - new Date()) / (1000 * 60 * 60 * 24))
                  : null;
                const dueTagClass = daysUntilDue == null ? '' : daysUntilDue < 0 ? 'inv-tag--bad' : daysUntilDue <= 7 ? 'inv-tag--low' : 'inv-tag--good';
                const dueLabel =
                  daysUntilDue == null
                    ? formatDate(template.nextDueDate)
                    : daysUntilDue < 0
                      ? `Overdue since ${formatDate(template.nextDueDate)}`
                      : daysUntilDue === 0
                        ? 'Due today'
                        : `Due in ${daysUntilDue} day${daysUntilDue === 1 ? '' : 's'}`;
                return (
                  <li key={template.id} className="inv-item">
                    <div className="inv-item__body" onClick={() => openTemplateHistory(template)} style={{ cursor: 'pointer' }}>
                      <div className="inv-item__name">
                        {template.title}
                        <span className="inv-tag">{template.categoryName}</span>
                        <span className="inv-tag inv-tag--info">{FREQUENCY_LABEL[template.frequency]}</span>
                        {!template.isActive && <span className="inv-tag inv-tag--off">Paused</span>}
                      </div>
                      <div className="inv-item__meta">
                        <span className={`inv-tag ${dueTagClass}`}>{dueLabel}</span>
                      </div>
                    </div>
                    <div className="inv-item__actions">
                      {template.isActive && (
                        <button
                          type="button"
                          className="btn-secondary"
                          onClick={(e) => {
                            e.stopPropagation();
                            openOccurrenceForm(template);
                          }}
                        >
                          Log this month
                        </button>
                      )}
                      <button
                        type="button"
                        className="inv-linkbtn"
                        onClick={(e) => {
                          e.stopPropagation();
                          openTemplateForm(template);
                        }}
                      >
                        Edit
                      </button>
                      <button
                        type="button"
                        className="inv-linkbtn"
                        onClick={(e) => {
                          e.stopPropagation();
                          toggleTemplateActive(template);
                        }}
                      >
                        {template.isActive ? 'Pause' : 'Resume'}
                      </button>
                    </div>
                  </li>
                );
              })}
            </ul>
          )}
        </div>
      )}

      {tab === 'vendors' && (
        <VendorDirectory
          vendors={vendors}
          emptyHint="No vendors yet. Add anyone you regularly pay for supplies or services."
          deleteNote="Expenses already logged against them keep the vendor's name."
          onAdd={() => openVendorForm(null)}
          onEdit={openVendorForm}
          onDelete={deleteVendor}
        />
      )}

      {tab === 'categories' && (
        <div>
          <p className="inv-panel__hint">
            Tag a category as Interest or Income Tax to pull it into the Profit &amp; Loss report's own rows for
            those, instead of counting it as an ordinary operating expense. Use a dedicated category for each —
            tagging a category shared with other expenses reclassifies all of them too.
          </p>
          {(categories || []).length === 0 ? (
            <p className="inv-panel__hint">No categories yet. Log an expense first to create one.</p>
          ) : (
            <ul className="inv-list">
              {categories.map((cat) => (
                <li key={cat.id} className="inv-item">
                  <div className="inv-item__body">
                    <div className="inv-item__name">
                      {cat.name}
                      {cat.isInterest && <span className="inv-tag inv-tag--low">Interest</span>}
                      {cat.isTax && <span className="inv-tag inv-tag--low">Income Tax</span>}
                    </div>
                    <div className="inv-item__meta">
                      <label style={{ marginRight: 16 }}>
                        <input
                          type="checkbox"
                          checked={cat.isInterest}
                          onChange={() => toggleCategoryFlag(cat, 'isInterest')}
                        />{' '}
                        Interest (loan EMI)
                      </label>
                      <label>
                        <input
                          type="checkbox"
                          checked={cat.isTax}
                          onChange={() => toggleCategoryFlag(cat, 'isTax')}
                        />{' '}
                        Income Tax
                      </label>
                    </div>
                  </div>
                </li>
              ))}
            </ul>
          )}
        </div>
      )}

      {/* Confirm tagging a category as Interest/Tax — shows how many
          existing expenses would retroactively count toward that P&L row,
          so ticking the wrong category doesn't silently misstate every
          past report. */}
      {pendingCategoryTag && (
        <div className="glass-backdrop inv-panel__backdrop" onClick={() => setPendingCategoryTag(null)}>
          <div
            className="glass-panel inv-panel__modal modal-form__panel"
            role="dialog"
            aria-modal="true"
            aria-labelledby="categoryTagTitle"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="modal-form">
              <div className="modal-form__head">
                <div className="modal-form__head-row">
                  <h3 id="categoryTagTitle">
                    Tag "{pendingCategoryTag.category.name}" as {pendingCategoryTag.field === 'isInterest' ? 'Interest' : 'Income Tax'}?
                  </h3>
                  <button
                    type="button"
                    className="modal-form__close"
                    onClick={() => setPendingCategoryTag(null)}
                    aria-label="Close"
                  >
                    ×
                  </button>
                </div>
              </div>
              <div className="modal-form__body">
                {categoryTagError && (
                  <div className="form-banner form-banner--error form-banner--flash">{categoryTagError}</div>
                )}
                {pendingCategoryTag.impact === null ? (
                  <p className="inv-panel__hint">Checking…</p>
                ) : pendingCategoryTag.impact.count === 0 ? (
                  <p className="inv-panel__hint">
                    No expenses logged under this category yet — safe to tag. Every expense filed here from now on
                    will count as {pendingCategoryTag.field === 'isInterest' ? 'Interest' : 'Income Tax'} in the P&amp;L report.
                  </p>
                ) : (
                  <p className="inv-panel__hint">
                    This reclassifies <strong>{pendingCategoryTag.impact.count} expense{pendingCategoryTag.impact.count === 1 ? '' : 's'}</strong> totaling{' '}
                    <strong>{formatPrice(pendingCategoryTag.impact.total)}</strong>{' '}
                    ({formatDate(pendingCategoryTag.impact.earliestDate)}
                    {pendingCategoryTag.impact.earliestDate !== pendingCategoryTag.impact.latestDate
                      ? ` – ${formatDate(pendingCategoryTag.impact.latestDate)}`
                      : ''}
                    ) as {pendingCategoryTag.field === 'isInterest' ? 'Interest' : 'Income Tax'} in every past and future
                    Profit &amp; Loss report, removing them from Expenses. If this category is shared with unrelated
                    expenses, cancel and move this one to a dedicated category instead.
                  </p>
                )}
              </div>
              <div className="modal-form__foot">
                <div className="modal-form__foot-actions">
                  <button
                    type="button"
                    className="btn-secondary"
                    onClick={() => setPendingCategoryTag(null)}
                    disabled={categoryTagSubmitting}
                  >
                    Cancel
                  </button>
                  <button
                    type="button"
                    className="btn-accent"
                    disabled={categoryTagSubmitting || pendingCategoryTag.impact === null}
                    onClick={confirmCategoryTag}
                  >
                    {categoryTagSubmitting ? 'Saving…' : 'Tag category'}
                  </button>
                </div>
              </div>
            </div>
          </div>
        </div>
      )}

        </>
      )}

      {/* New / edit expense */}
      {showExpenseForm && (
        <div className="glass-backdrop inv-panel__backdrop">
          <div
            className="glass-panel inv-panel__modal inv-panel__modal--wide modal-form__panel"
            role="dialog"
            aria-modal="true"
            aria-labelledby="expenseModalTitle"
            onClick={(e) => e.stopPropagation()}
          >
            {/* Not a <form onSubmit> — this modal also holds the read-only
                summary view (viewMode) and the inline "add payment" fields,
                and a native form submits on Enter from any text input inside
                it. That fired handleExpenseSubmit by accident (e.g. focus
                landing in a text field right as "Edit details" swapped this
                same panel into the editable form). Save below calls it
                directly instead, so only that click can trigger a save. */}
            <div className="modal-form">
              <div className="modal-form__head">
                <div className="modal-form__head-row">
                  <h3 id="expenseModalTitle">
                    {viewMode
                      ? expenseForm.title
                      : loggingTemplate
                        ? `Log: ${loggingTemplate.title}`
                        : editingExpenseId
                          ? 'Edit expense'
                          : 'New expense'}
                  </h3>
                  <button
                    type="button"
                    className="modal-form__close"
                    onClick={closeExpenseForm}
                    disabled={submitting}
                    aria-label="Close"
                  >
                    ×
                  </button>
                </div>
              </div>

              <div className="modal-form__body modal-form__body--asset">
                {formError && <div className="form-banner form-banner--error form-banner--flash">{formError}</div>}

                {/* Read-only summary — a row click lands here first, not in
                    the editable form. "Edit details" below switches this
                    same modal into the form beneath. */}
                {viewMode ? (
                  <dl className="asset-detail__grid field--span2" style={{ marginBottom: 16 }}>
                    <div>
                      <dt>Category</dt>
                      <dd>{expenseForm.categoryName || '—'}</dd>
                    </div>
                    {expenseForm.vendorName && (
                      <div>
                        <dt>Vendor</dt>
                        <dd>{expenseForm.vendorName}</dd>
                      </div>
                    )}
                    <div>
                      <dt>Amount</dt>
                      <dd>{formatPrice(expenseForm.amount)}</dd>
                    </div>
                    <div>
                      <dt>Date</dt>
                      <dd>{formatDate(expenseForm.expenseDate)}</dd>
                    </div>
                    {expenseForm.description && (
                      <div>
                        <dt>Notes</dt>
                        <dd>{expenseForm.description}</dd>
                      </div>
                    )}
                    {expenseForm.hasBillDocument && (
                      <div>
                        <dt>Receipt</dt>
                        <dd>
                          <button
                            type="button"
                            className="inv-linkbtn"
                            onClick={() => viewBill({ id: editingExpenseId })}
                          >
                            View receipt
                          </button>
                        </dd>
                      </div>
                    )}
                  </dl>
                ) : (
                  <>
                    <div className="field field--span2">
                      <label htmlFor="expenseTitle">
                        Title <Req />
                      </label>
                      <CategoryField
                        id="expenseTitle"
                        aria-invalid={Boolean(expenseFieldErrors.title)}
                        value={expenseForm.title}
                        options={titleOptions}
                        maxLength={120}
                        onChange={(title) => {
                          setExpenseForm((f) => ({ ...f, title }));
                          if (expenseFieldErrors.title) setExpenseFieldErrors((f) => ({ ...f, title: undefined }));
                        }}
                        placeholder="Pick a title or type your own"
                        // Only grabs focus opening a blank form. Autofocusing
                        // it after "Edit details" put the cursor mid-click,
                        // which is how a leftover Enter keypress ended up
                        // submitting the form right after opening it.
                        autoFocus={!editingExpenseId}
                      />
                      {expenseFieldErrors.title ? (
                        <span className="field__error">{expenseFieldErrors.title}</span>
                      ) : null}
                    </div>

                    <div className="field">
                      <label htmlFor="expenseCategory">
                        Category <Req />
                      </label>
                      <CategoryField
                        id="expenseCategory"
                        value={expenseForm.categoryName}
                        onChange={(name) => {
                          setExpenseForm((f) => ({ ...f, categoryName: name }));
                          if (expenseFieldErrors.categoryName) setExpenseFieldErrors((f) => ({ ...f, categoryName: undefined }));
                        }}
                        options={categoryOptions}
                      />
                      {expenseFieldErrors.categoryName ? (
                        <span className="field__error">{expenseFieldErrors.categoryName}</span>
                      ) : (
                        <span className="field__hint">Pick from the list or type a new one — it's added the first time it's used.</span>
                      )}
                    </div>

                    <div className="field">
                      <label htmlFor="expenseVendor">Vendor</label>
                      <VendorField
                        id="expenseVendor"
                        value={expenseForm.vendorName}
                        vendors={vendors}
                        onChange={(name) =>
                          setExpenseForm((f) => ({
                            ...f,
                            vendorName: name,
                            vendorId: '',
                            // Typing over a picked vendor must not hand their details to a new one.
                            ...(f.vendorId
                              ? { vendorContactPerson: '', vendorPhone: '', vendorAltPhone: '', vendorEmail: '', vendorSpecialty: '' }
                              : {}),
                          }))
                        }
                        onPick={(vendor) =>
                          setExpenseForm((f) => ({
                            ...f,
                            vendorId: String(vendor.id),
                            vendorName: vendor.name,
                            vendorContactPerson: vendor.contactPerson || '',
                            vendorPhone: vendor.phone || '',
                            vendorAltPhone: vendor.altPhone || '',
                            vendorEmail: vendor.email || '',
                            vendorSpecialty: vendor.specialty || '',
                          }))
                        }
                      />
                      <span className="field__hint">
                        {expenseForm.vendorId
                          ? 'Existing vendor — details below are theirs on file.'
                          : expenseForm.vendorName.trim()
                            ? 'No match — this will be added as a new vendor.'
                            : 'Search by name or phone, or type a new vendor.'}
                      </span>
                    </div>

                    <div className="field">
                      <label htmlFor="expenseVendorContact">Vendor contact person</label>
                      <input
                        id="expenseVendorContact"
                        value={expenseForm.vendorContactPerson}
                        onChange={(e) => setExpenseForm((f) => ({ ...f, vendorContactPerson: e.target.value }))}
                      />
                    </div>
                    <div className="field">
                      <label htmlFor="expenseVendorPhone">Vendor phone</label>
                      <input
                        id="expenseVendorPhone"
                        aria-invalid={Boolean(expenseFieldErrors.vendorPhone)}
                        value={expenseForm.vendorPhone}
                        onChange={(e) => {
                          setExpenseForm((f) => ({ ...f, vendorPhone: typedMobile(e.target.value) }));
                          if (expenseFieldErrors.vendorPhone) setExpenseFieldErrors((f) => ({ ...f, vendorPhone: undefined }));
                        }}
                        type="tel"
                        inputMode="numeric"
                        maxLength={10}
                        placeholder="10-digit mobile"
                      />
                      {expenseFieldErrors.vendorPhone ? (
                        <span className="field__error">{expenseFieldErrors.vendorPhone}</span>
                      ) : null}
                    </div>
                    <div className="field">
                      <label htmlFor="expenseVendorAltPhone">Vendor alternate phone</label>
                      <input
                        id="expenseVendorAltPhone"
                        aria-invalid={Boolean(expenseFieldErrors.vendorAltPhone)}
                        value={expenseForm.vendorAltPhone}
                        onChange={(e) => {
                          setExpenseForm((f) => ({ ...f, vendorAltPhone: typedMobile(e.target.value) }));
                          if (expenseFieldErrors.vendorAltPhone) setExpenseFieldErrors((f) => ({ ...f, vendorAltPhone: undefined }));
                        }}
                        type="tel"
                        inputMode="numeric"
                        maxLength={10}
                        placeholder="10-digit mobile (optional)"
                      />
                      {expenseFieldErrors.vendorAltPhone ? (
                        <span className="field__error">{expenseFieldErrors.vendorAltPhone}</span>
                      ) : null}
                    </div>
                    <div className="field">
                      <label htmlFor="expenseVendorEmail">Vendor email</label>
                      <input
                        id="expenseVendorEmail"
                        value={expenseForm.vendorEmail}
                        onChange={(e) => setExpenseForm((f) => ({ ...f, vendorEmail: e.target.value }))}
                      />
                    </div>
                    <div className="field">
                      <label htmlFor="expenseVendorSpecialty">Vendor specialty</label>
                      <input
                        id="expenseVendorSpecialty"
                        value={expenseForm.vendorSpecialty}
                        onChange={(e) => setExpenseForm((f) => ({ ...f, vendorSpecialty: e.target.value }))}
                        placeholder="AC service, Electrical, Lift AMC…"
                      />
                    </div>

                    <div className="field">
                      <label htmlFor="expenseAmount">
                        Amount <Req />
                      </label>
                      <input
                        id="expenseAmount"
                        type="number"
                        min="0"
                        step="0.01"
                        aria-invalid={Boolean(expenseFieldErrors.amount)}
                        value={expenseForm.amount}
                        onChange={(e) => {
                          setExpenseForm((f) => ({ ...f, amount: e.target.value }));
                          if (expenseFieldErrors.amount) setExpenseFieldErrors((f) => ({ ...f, amount: undefined }));
                        }}
                      />
                      {expenseFieldErrors.amount ? (
                        <span className="field__error">{expenseFieldErrors.amount}</span>
                      ) : null}
                    </div>

                    {!editingExpenseId && (
                      <>
                        <div className="field">
                          <label htmlFor="expensePaymentStatus">
                            Payment status <Req />
                          </label>
                          <select
                            id="expensePaymentStatus"
                            value={expenseForm.paymentStatus}
                            onChange={(e) => setExpenseForm((f) => ({ ...f, paymentStatus: e.target.value }))}
                          >
                            <option value="PAID">Paid</option>
                            <option value="PARTIAL">Partially paid</option>
                            <option value="PENDING">Pending</option>
                          </select>
                        </div>

                        {expenseForm.paymentStatus !== 'PENDING' && (
                          <div className="field">
                            <label htmlFor="expensePaymentMethod">
                              Paid via <Req />
                            </label>
                            <select
                              id="expensePaymentMethod"
                              value={expenseForm.paymentMethod}
                              onChange={(e) => setExpenseForm((f) => ({ ...f, paymentMethod: e.target.value }))}
                            >
                              {PAYMENT_METHOD_OPTIONS.map(([value, label]) => (
                                <option key={value} value={value}>
                                  {label}
                                </option>
                              ))}
                            </select>
                          </div>
                        )}

                        {expenseForm.paymentStatus !== 'PENDING' && PAYMENT_REFERENCE_LABEL[expenseForm.paymentMethod] && (
                          <div className="field">
                            <label htmlFor="expenseReferenceNumber">{PAYMENT_REFERENCE_LABEL[expenseForm.paymentMethod]}</label>
                            <input
                              id="expenseReferenceNumber"
                              value={expenseForm.referenceNumber}
                              onChange={(e) => setExpenseForm((f) => ({ ...f, referenceNumber: e.target.value }))}
                            />
                          </div>
                        )}

                        {expenseForm.paymentStatus === 'PARTIAL' && (
                          <div className="field">
                            <label htmlFor="expenseAmountPaid">Amount paid so far</label>
                            <input
                              id="expenseAmountPaid"
                              type="number"
                              min="0"
                              step="0.01"
                              max={expenseForm.amount || undefined}
                              value={expenseForm.amountPaid}
                              onChange={(e) => setExpenseForm((f) => ({ ...f, amountPaid: e.target.value }))}
                            />
                          </div>
                        )}
                      </>
                    )}

                    <div className="field">
                      <label htmlFor="expenseDate">
                        Date <Req />
                      </label>
                      <input
                        id="expenseDate"
                        type="date"
                        max={todayIso()}
                        aria-invalid={Boolean(expenseFieldErrors.expenseDate)}
                        value={expenseForm.expenseDate}
                        onChange={(e) => {
                          setExpenseForm((f) => ({ ...f, expenseDate: e.target.value }));
                          if (expenseFieldErrors.expenseDate) setExpenseFieldErrors((f) => ({ ...f, expenseDate: undefined }));
                        }}
                      />
                      {expenseFieldErrors.expenseDate ? (
                        <span className="field__error">{expenseFieldErrors.expenseDate}</span>
                      ) : null}
                    </div>

                    <div className="field">
                      <label htmlFor="expenseDescription">Notes</label>
                      <input
                        id="expenseDescription"
                        value={expenseForm.description}
                        onChange={(e) => setExpenseForm((f) => ({ ...f, description: e.target.value }))}
                      />
                    </div>

                    <div className="field">
                      <label htmlFor="expenseBill">Receipt / bill (image or PDF)</label>
                      <input
                        id="expenseBill"
                        type="file"
                        accept="image/jpeg,image/png,image/webp,application/pdf"
                        onChange={(e) => setExpenseBillFile(e.target.files?.[0] || null)}
                      />
                    </div>
                  </>
                )}

                {/* A bill can be settled in several payments, so once it
                    exists this list — not a single status field — is what
                    "how much has been paid" actually means. */}
                {editingExpenseId && (
                  <div className="field field--span2">
                    <span className="field__group-label">Payments</span>
                    <p className="field__hint" style={{ marginTop: -2, marginBottom: 8 }}>
                      {formatPrice(expenseForm.amountPaid || 0)} of {formatPrice(expenseForm.amount || 0)} paid
                      {Number(expenseForm.amount) > Number(expenseForm.amountPaid || 0) &&
                        ` · ₹${(Number(expenseForm.amount) - Number(expenseForm.amountPaid || 0)).toFixed(2)} left`}
                    </p>

                    {payments.length > 0 && (
                      <ul className="inv-list" style={{ marginBottom: 10 }}>
                        {payments.map((p) => (
                          <li key={p.id} className="inv-item">
                            <div className="inv-item__body">
                              <div className="inv-item__name">
                                {formatPrice(p.amount)}
                                <span className={`inv-tag ${PAYMENT_TAG_CLASS[p.paymentMethod]}`}>
                                  {PAYMENT_LABEL[p.paymentMethod]}
                                </span>
                              </div>
                              <div className="inv-item__meta">
                                {formatDate(p.paidDate)}
                                {p.referenceNumber && ` · ${PAYMENT_REFERENCE_LABEL[p.paymentMethod] || 'Ref'}: ${p.referenceNumber}`}
                              </div>
                            </div>
                            <div className="inv-item__actions">
                              <button type="button" className="inv-danger" onClick={() => handleDeletePayment(p)}>
                                Remove
                              </button>
                            </div>
                          </li>
                        ))}
                      </ul>
                    )}

                    {paymentError && <div className="form-banner form-banner--error form-banner--flash">{paymentError}</div>}

                    {/* Enter in any of these three fields still submits the
                        payment directly (handy for keyboard-only entry).
                        This section lives inside the same <form> as the
                        expense's own Save button, so Enter's default
                        (submitting the nearest form) has to be stopped from
                        reaching handleExpenseSubmit and redirected here
                        instead. The button below is the discoverable path —
                        Enter alone wasn't obvious. */}
                    {Number(expenseForm.amountPaid || 0) < Number(expenseForm.amount || 0) && (
                      <div
                        className="field-row field-row--triple"
                        onKeyDown={(e) => {
                          if (e.key !== 'Enter') return;
                          e.preventDefault();
                          if (!addingPayment) handleAddPayment(e);
                        }}
                      >
                        <div className="field">
                          <label htmlFor="newPaymentAmount">Amount</label>
                          <input
                            id="newPaymentAmount"
                            type="number"
                            min="0"
                            step="0.01"
                            max={Number(expenseForm.amount) - Number(expenseForm.amountPaid || 0)}
                            value={newPayment.amount}
                            onChange={(e) => setNewPayment((f) => ({ ...f, amount: e.target.value }))}
                          />
                        </div>
                        <div className="field">
                          <label htmlFor="newPaymentMethod">Paid via</label>
                          <select
                            id="newPaymentMethod"
                            value={newPayment.paymentMethod}
                            onChange={(e) => setNewPayment((f) => ({ ...f, paymentMethod: e.target.value }))}
                          >
                            {PAYMENT_METHOD_OPTIONS.map(([value, label]) => (
                              <option key={value} value={value}>
                                {label}
                              </option>
                            ))}
                          </select>
                        </div>
                        <div className="field">
                          <label htmlFor="newPaymentDate">Date</label>
                          <input
                            id="newPaymentDate"
                            type="date"
                            value={newPayment.paidDate}
                            onChange={(e) => setNewPayment((f) => ({ ...f, paidDate: e.target.value }))}
                          />
                        </div>
                        {PAYMENT_REFERENCE_LABEL[newPayment.paymentMethod] && (
                          <div className="field" style={{ gridColumn: '1 / -1' }}>
                            <label htmlFor="newPaymentReference">{PAYMENT_REFERENCE_LABEL[newPayment.paymentMethod]}</label>
                            <input
                              id="newPaymentReference"
                              value={newPayment.referenceNumber}
                              onChange={(e) => setNewPayment((f) => ({ ...f, referenceNumber: e.target.value }))}
                            />
                          </div>
                        )}
                        <div style={{ gridColumn: '1 / -1' }}>
                          <button
                            type="button"
                            className="btn-accent"
                            disabled={addingPayment}
                            onClick={(e) => handleAddPayment(e)}
                          >
                            {addingPayment ? 'Adding…' : 'Add payment'}
                          </button>
                        </div>
                      </div>
                    )}
                  </div>
                )}
              </div>

              <div className="modal-form__foot">
                <div className="modal-form__foot-actions">
                  {editingExpenseId && (
                    <button
                      type="button"
                      className="btn-danger"
                      style={{ marginRight: 'auto' }}
                      disabled={submitting}
                      onClick={() => deleteExpense({ id: editingExpenseId, title: expenseForm.title })}
                    >
                      Delete
                    </button>
                  )}
                  {viewMode ? (
                    <>
                      <button type="button" className="btn-secondary btn-close-red" onClick={closeExpenseForm}>
                        Close
                      </button>
                      <button type="button" className="btn-accent" onClick={() => setViewMode(false)}>
                        Edit details
                      </button>
                    </>
                  ) : (
                    <>
                      <button type="button" className="btn-secondary" onClick={closeExpenseForm} disabled={submitting}>
                        Cancel
                      </button>
                      <button type="button" className="btn-accent" disabled={submitting || !categoriesReady} onClick={handleExpenseSubmit}>
                        {submitting ? 'Saving…' : 'Save'}
                      </button>
                    </>
                  )}
                </div>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* New / edit recurring template */}
      {showTemplateForm && (
        <div className="glass-backdrop inv-panel__backdrop">
          <div
            className="glass-panel inv-panel__modal inv-panel__modal--wide modal-form__panel"
            role="dialog"
            aria-modal="true"
            aria-labelledby="templateModalTitle"
            onClick={(e) => e.stopPropagation()}
          >
            <form className="modal-form" onSubmit={handleTemplateSubmit} noValidate>
              <div className="modal-form__head">
                <div className="modal-form__head-row">
                  <h3 id="templateModalTitle">{editingTemplateId ? 'Edit recurring expense' : 'New recurring expense'}</h3>
                  <button
                    type="button"
                    className="modal-form__close"
                    onClick={() => setShowTemplateForm(false)}
                    disabled={submitting}
                    aria-label="Close"
                  >
                    ×
                  </button>
                </div>
              </div>

              <div className="modal-form__body modal-form__body--asset">
                {formError && <div className="form-banner form-banner--error form-banner--flash">{formError}</div>}

                <div className="field field--span2">
                  <label htmlFor="templateTitle">
                    Title <Req />
                  </label>
                  <CategoryField
                    id="templateTitle"
                    aria-invalid={Boolean(templateFieldErrors.title)}
                    value={templateForm.title}
                    options={titleOptions}
                    maxLength={120}
                    onChange={(title) => {
                      setTemplateForm((f) => ({ ...f, title }));
                      if (templateFieldErrors.title) setTemplateFieldErrors((f) => ({ ...f, title: undefined }));
                    }}
                    placeholder="Rent, electricity bill…"
                    autoFocus
                  />
                  {templateFieldErrors.title ? (
                    <span className="field__error">{templateFieldErrors.title}</span>
                  ) : null}
                </div>

                <div className="field">
                  <label htmlFor="templateCategory">
                    Category <Req />
                  </label>
                  <CategoryField
                    id="templateCategory"
                    value={templateForm.categoryName}
                    onChange={(name) => {
                      setTemplateForm((f) => ({ ...f, categoryName: name }));
                      if (templateFieldErrors.categoryName) setTemplateFieldErrors((f) => ({ ...f, categoryName: undefined }));
                    }}
                    options={categoryOptions}
                  />
                  {templateFieldErrors.categoryName ? (
                    <span className="field__error">{templateFieldErrors.categoryName}</span>
                  ) : null}
                </div>

                <div className="field">
                  <label htmlFor="templateFrequency">
                    Repeats <Req />
                  </label>
                  <select
                    id="templateFrequency"
                    value={templateForm.frequency}
                    onChange={(e) => setTemplateForm((f) => ({ ...f, frequency: e.target.value }))}
                  >
                    <option value="MONTHLY">Monthly</option>
                    <option value="QUARTERLY">Quarterly</option>
                    <option value="YEARLY">Yearly</option>
                  </select>
                </div>

                <div className="field">
                  <label htmlFor="templateNextDue">
                    {DUE_UNIT[templateForm.frequency]?.label || 'Next'} due date <Req />
                  </label>
                  <input
                    id="templateNextDue"
                    type="date"
                    aria-invalid={Boolean(templateFieldErrors.nextDueDate)}
                    value={templateForm.nextDueDate}
                    onChange={(e) => {
                      setTemplateForm((f) => ({ ...f, nextDueDate: e.target.value }));
                      if (templateFieldErrors.nextDueDate) setTemplateFieldErrors((f) => ({ ...f, nextDueDate: undefined }));
                    }}
                  />
                  {templateFieldErrors.nextDueDate ? (
                    <span className="field__error">{templateFieldErrors.nextDueDate}</span>
                  ) : (
                    <span className="field__hint">
                      Due every {DUE_UNIT[templateForm.frequency]?.unit || 'month'}. Moves ahead one {DUE_UNIT[templateForm.frequency]?.unit || 'month'} each time you log it.
                    </span>
                  )}
                </div>
              </div>

              <div className="modal-form__foot">
                <div className="modal-form__foot-actions">
                  <button type="button" className="btn-secondary" onClick={() => setShowTemplateForm(false)} disabled={submitting}>
                    Cancel
                  </button>
                  <button type="submit" className="btn-accent" disabled={submitting}>
                    {submitting ? 'Saving…' : 'Save'}
                  </button>
                </div>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Recurring template's occurrence history — every expense it has
          generated so far, each opening straight into its own Payments
          section (view mode), the same way a click from the main Expenses
          list does. */}
      {templateHistory && (
        <div className="glass-backdrop inv-panel__backdrop">
          <div
            className="glass-panel inv-panel__modal"
            role="dialog"
            aria-modal="true"
            aria-labelledby="templateHistoryTitle"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="inv-modal__head">
              <div>
                <h3 id="templateHistoryTitle">{templateHistory.template.title}</h3>
                <p className="inv-modal__sub">
                  {templateHistory.template.categoryName} · {FREQUENCY_LABEL[templateHistory.template.frequency]}
                </p>
              </div>
              <button
                type="button"
                className="inv-modal__close"
                onClick={() => setTemplateHistory(null)}
                aria-label="Close"
              >
                ×
              </button>
            </div>

            <div className="inv-modal__body">
              {templateHistoryLoading ? (
                <PageLoader inline label="Loading" />
              ) : templateHistory.expenses.length === 0 ? (
                <p className="inv-panel__hint">
                  Nothing generated yet — the first one lands here once "Next due date" arrives.
                </p>
              ) : (
                <ul className="inv-list">
                  {templateHistory.expenses.map((expense) => (
                    <li key={expense.id} className="inv-item">
                      <div
                        className="inv-item__body"
                        style={{ cursor: 'pointer' }}
                        onClick={() => {
                          setTemplateHistory(null);
                          openExpenseForm(expense, 'view');
                        }}
                      >
                        <div className="inv-item__name">
                          {formatDate(expense.expenseDate)}
                          {expense.paymentStatus !== 'PAID' && (
                            <span className={`inv-tag ${PAYMENT_STATUS_TAG_CLASS[expense.paymentStatus]}`}>
                              {PAYMENT_STATUS_LABEL[expense.paymentStatus]}
                            </span>
                          )}
                        </div>
                        <div className="inv-item__meta">
                          {formatPrice(expense.amount)}
                          {expense.amountPaid < expense.amount &&
                            ` · ${formatPrice(expense.amountPaid || 0)} paid so far`}
                        </div>
                      </div>
                    </li>
                  ))}
                </ul>
              )}
            </div>
          </div>
        </div>
      )}

      {/* New / edit vendor — same shared directory Assets uses. */}
      {showVendorForm && (
        <div className="glass-backdrop inv-panel__backdrop">
          <div
            className="glass-panel inv-panel__modal modal-form__panel"
            role="dialog"
            aria-modal="true"
            aria-labelledby="expVendorModalTitle"
            onClick={(e) => e.stopPropagation()}
          >
            <form className="modal-form" onSubmit={handleVendorSubmit} noValidate>
              <div className="modal-form__head">
                <div className="modal-form__head-row">
                  <h3 id="expVendorModalTitle">{editingVendorId ? 'Edit vendor' : 'Add vendor'}</h3>
                  <button
                    type="button"
                    className="modal-form__close"
                    onClick={() => setShowVendorForm(false)}
                    disabled={submitting}
                    aria-label="Close"
                  >
                    ×
                  </button>
                </div>
              </div>

              <div className="modal-form__body">
                {formError && <div className="form-banner form-banner--error form-banner--flash">{formError}</div>}

                <div className="field">
                  <label htmlFor="expVendorName">
                    Shop / business name <Req />
                  </label>
                  <input
                    id="expVendorName"
                    placeholder="e.g. Sai Electricals"
                    aria-invalid={Boolean(vendorFieldErrors.name)}
                    value={vendorForm.name}
                    onChange={(e) => {
                      setVendorForm((f) => ({ ...f, name: e.target.value }));
                      if (vendorFieldErrors.name) setVendorFieldErrors((f) => ({ ...f, name: undefined }));
                    }}
                    autoFocus
                  />
                  {vendorFieldErrors.name ? <span className="field__error">{vendorFieldErrors.name}</span> : null}
                </div>
                <div className="field">
                  <label htmlFor="expVendorContact">Contact person</label>
                  <input
                    id="expVendorContact"
                    value={vendorForm.contactPerson}
                    placeholder="Who you speak to there"
                    onChange={(e) => setVendorForm((f) => ({ ...f, contactPerson: e.target.value }))}
                  />
                </div>
                <div className="field">
                  <label htmlFor="expVendorPhone">Phone</label>
                  <input
                    id="expVendorPhone"
                    aria-invalid={Boolean(vendorFieldErrors.phone)}
                    value={vendorForm.phone}
                    onChange={(e) => {
                      setVendorForm((f) => ({ ...f, phone: typedMobile(e.target.value) }));
                      if (vendorFieldErrors.phone) setVendorFieldErrors((f) => ({ ...f, phone: undefined }));
                    }}
                    type="tel"
                    inputMode="numeric"
                    maxLength={10}
                    placeholder="10-digit mobile"
                  />
                  {vendorFieldErrors.phone ? <span className="field__error">{vendorFieldErrors.phone}</span> : null}
                </div>
                <div className="field">
                  <label htmlFor="expVendorAltPhone">Alternate phone</label>
                  <input
                    id="expVendorAltPhone"
                    aria-invalid={Boolean(vendorFieldErrors.altPhone)}
                    value={vendorForm.altPhone}
                    onChange={(e) => {
                      setVendorForm((f) => ({ ...f, altPhone: typedMobile(e.target.value) }));
                      if (vendorFieldErrors.altPhone) setVendorFieldErrors((f) => ({ ...f, altPhone: undefined }));
                    }}
                    type="tel"
                    inputMode="numeric"
                    maxLength={10}
                    placeholder="10-digit mobile (optional)"
                  />
                  {vendorFieldErrors.altPhone ? (
                    <span className="field__error">{vendorFieldErrors.altPhone}</span>
                  ) : null}
                </div>
                <div className="field">
                  <label htmlFor="expVendorEmail">Email</label>
                  <input
                    id="expVendorEmail"
                    value={vendorForm.email}
                    onChange={(e) => setVendorForm((f) => ({ ...f, email: e.target.value }))}
                  />
                </div>
                <div className="field">
                  <label htmlFor="expVendorSpecialty">Specialty</label>
                  <input
                    id="expVendorSpecialty"
                    value={vendorForm.specialty}
                    onChange={(e) => setVendorForm((f) => ({ ...f, specialty: e.target.value }))}
                  />
                </div>
                <div className="field">
                  <label htmlFor="expVendorNotes">Notes</label>
                  <input
                    id="expVendorNotes"
                    value={vendorForm.notes}
                    onChange={(e) => setVendorForm((f) => ({ ...f, notes: e.target.value }))}
                  />
                </div>
              </div>

              <div className="modal-form__foot">
                <div className="modal-form__foot-actions">
                  <button type="button" className="btn-secondary" onClick={() => setShowVendorForm(false)} disabled={submitting}>
                    Cancel
                  </button>
                  <button type="submit" className="btn-accent" disabled={submitting}>
                    {submitting ? 'Saving…' : 'Save'}
                  </button>
                </div>
              </div>
            </form>
          </div>
        </div>
      )}

      {billPreviewUrl && (
        <div className="glass-backdrop inv-panel__backdrop" onClick={closeBillPreview}>
          <div
            className="glass-panel inv-panel__modal inv-panel__modal--wide modal-form__panel"
            role="dialog"
            aria-modal="true"
            aria-label="Bill preview"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="modal-form">
              <div className="modal-form__head">
                <div className="modal-form__head-row">
                  <h3>Bill</h3>
                  <button type="button" className="btn-secondary btn-close-red" onClick={closeBillPreview}>
                    Close
                  </button>
                </div>
              </div>
              <iframe className="document-preview__frame" src={billPreviewUrl} title="Bill" />
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
