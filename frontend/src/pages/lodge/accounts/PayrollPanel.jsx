import { useCallback, useEffect, useState } from 'react';
import ActionModal from '../../../components/ActionModal';
import MotionButton from '../../../components/MotionButton';
import { KpiCheck, KpiClock, KpiRupee } from '../../../components/KpiGlyphs';
import { ApiError, apiDelete, apiGet, apiPatch, apiPost, apiPut } from '../../../lib/api';
import { getSession } from '../../../lib/auth';
import { TONE, formatDay, todayIso } from '../../../lib/accountsApi';
import { formatPrice } from '../priceFormat';
import { PAYMENT_METHOD_OPTIONS } from '../paymentMethods';
import SectionTabs from '../SectionTabs';
import { Avatar, ExportButtons, Pill, Stat, StatRow } from './AccountsKit';

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const n = (v) => Number(v) || 0;
const num = (s) => {
  const v = Number(String(s).trim());
  return String(s).trim() === '' || !Number.isFinite(v) ? null : v;
};
const monthKey = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`;
const monthTitle = (key) => {
  const [y, m] = key.split('-');
  return `${MONTHS[Number(m) - 1]} ${y}`;
};
const errorText = (err, fallback) => (err instanceof ApiError ? err.message : fallback);

const STATUS = { PAID: ['Paid', 'good'], PART_PAID: ['Part paid', 'low'], UNPAID: ['Unpaid', 'bad'] };
const statusOf = (r) => STATUS[r.status] || ['Not set', 'off'];

// Staff salaries: who is on payroll, each month's salary sheet and advances.
// Every payment is booked as a normal expense under "Staff Salaries", so it also
// shows in Expenses, Income & Expense and Profit & Loss.
export default function PayrollPanel({ lodge, permissions = [], onOpenSection }) {
  const [tab, setTab] = useState('sheet');
  const tabs = [
    { id: 'sheet', name: 'Salary sheet' },
    { id: 'employees', name: 'Employees' },
    { id: 'advances', name: 'Advances' },
  ];
  return (
    <div>
      <div className="finance-tabs-row">
        <div className="finance-tabs">
          <SectionTabs ariaLabel="Staff salary sections" activeId={tab} onChange={setTab} tabs={tabs} />
        </div>
      </div>
      <div style={{ marginTop: 16 }}>
        {tab === 'sheet' && <SheetTab lodge={lodge} onOpenSection={onOpenSection} />}
        {tab === 'employees' && <EmployeesTab />}
        {tab === 'advances' && <AdvancesTab canSettle={permissions.includes('profitLoss.view')} />}
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Small form pieces
// ---------------------------------------------------------------------------

function Field({ id, label, children }) {
  return (
    <div className="field">
      <label htmlFor={id}>{label}</label>
      {children}
    </div>
  );
}

function MethodSelect({ id = 'pm-method', value, onChange }) {
  return (
    <Field id={id} label="Paid by">
      <select id={id} value={value} onChange={(e) => onChange(e.target.value)}>
        {PAYMENT_METHOD_OPTIONS.map(([key, label]) => (
          <option key={key} value={key}>{label}</option>
        ))}
      </select>
    </Field>
  );
}

// One modal wrapper: busy flag, inline error, and a save that closes on success.
function useSubmit(onDone) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const run = async (job, fallback = 'Could not save that.') => {
    setBusy(true);
    setError('');
    try {
      onDone(await job());
    } catch (err) {
      setError(errorText(err, fallback));
    } finally {
      setBusy(false);
    }
  };
  return { busy, error, setError, run };
}

// ---------------------------------------------------------------------------
// Salary sheet
// ---------------------------------------------------------------------------

function SheetTab({ lodge, onOpenSection }) {
  const token = getSession()?.token;
  const [month, setMonth] = useState(() => monthKey(new Date()));
  const [sheet, setSheet] = useState(null);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [reload, setReload] = useState(0);
  const [entry, setEntry] = useState(null); // { row, thenPay }
  const [pay, setPay] = useState(null); // { entryId, name, remaining, savedForPay }
  const [prompt, setPrompt] = useState(null); // a row with an unpaid advance

  const isCurrent = month === monthKey(new Date());
  const step = (by) => {
    const [y, m] = month.split('-').map(Number);
    setMonth(monthKey(new Date(y, m - 1 + by, 1)));
  };
  const refresh = useCallback(() => setReload((x) => x + 1), []);

  useEffect(() => {
    let ignore = false;
    apiGet(`/accounts/payroll/sheet?month=${month}`, { token })
      .then((data) => {
        if (ignore) return;
        setSheet(data);
        setError('');
      })
      .catch((err) => !ignore && setError(errorText(err, 'Could not load the salary sheet.')));
    return () => {
      ignore = true;
    };
  }, [token, month, reload]);

  const proceedPay = async (r) => {
    setNotice('');
    try {
      if (r.entryId) return setPay({ entryId: r.entryId, name: r.name, remaining: n(r.remaining), savedForPay: false });
      // Nothing saved for this month yet. If an advance is owed, ask whether to
      // cut it first; otherwise save the defaults and go straight to paying.
      if (n(r.advanceOutstanding) > 0) return setEntry({ row: r, thenPay: true });
      const res = await apiPut(`/accounts/payroll/sheet/${r.employeeId}?month=${month}`, { bonus: 0, deductions: 0, advanceRecovered: 0 }, { token });
      return setPay({ entryId: res.entryId, name: r.name, remaining: n(r.net), savedForPay: true });
    } catch (err) {
      return setNotice(errorText(err, 'Could not start that payment.'));
    }
  };

  // A saved salary that doesn't cut the advance this employee still owes: say
  // so before paying it in full, rather than letting it slip through.
  const startPay = (r) => {
    if (r.entryId && n(r.advanceOutstanding) > 0 && n(r.advanceRecovered) === 0) setPrompt(r);
    else proceedPay(r);
  };

  const closePay = async (paid) => {
    const p = pay;
    setPay(null);
    // Saved only to be able to pay it; dropped again if Pay is cancelled.
    if (!paid && p?.savedForPay) await apiDelete(`/accounts/payroll/entries/${p.entryId}`, { token }).catch(() => {});
    if (paid) setNotice(`Paid ${p.name}.`);
    refresh();
  };

  const getTable = () => ({
    title: 'Salary sheet',
    period: monthTitle(month),
    fileName: `Salary-sheet-${month}`,
    lodgeName: lodge?.name,
    columns: [
      { label: 'Employee', flex: 200 },
      { label: 'Designation', flex: 140 },
      ...['Base', 'Bonus', 'Deductions', 'Advance cut', 'Net', 'Paid', 'Remaining'].map((label) => ({ label, flex: 100, money: true })),
      { label: 'Status', flex: 90 },
    ],
    rows: (sheet?.rows || []).map((r) => [r.name, r.designation, n(r.baseSalary), n(r.bonus), n(r.deductions), n(r.advanceRecovered), n(r.net), n(r.paid), n(r.remaining), statusOf(r)[0]]),
    totals: ['Total', '', '', '', '', '', n(sheet?.totals?.payable), n(sheet?.totals?.paid), n(sheet?.totals?.pending), ''],
  });

  const rows = sheet?.rows || [];
  const advanceDue = (r) => n(r.advanceOutstanding) > 0 && !r.expenseId;
  const money = (v) => (n(v) === 0 ? '' : formatPrice(v));

  const actions = (r) => (
    <>
      {!r.expenseId && (
        <button type="button" className="btn-secondary reports-panel__compact-btn" onClick={() => setEntry({ row: r })}>Edit</button>
      )}
      {r.status !== 'PAID' && (n(r.net) > 0 || r.status === 'NOT_SET') && (
        <MotionButton type="button" className="btn-accent" onClick={() => startPay(r)}>
          {r.status === 'PART_PAID' ? 'Pay rest' : 'Pay'}
        </MotionButton>
      )}
      {r.expenseId && (
        <button type="button" className="btn-secondary reports-panel__compact-btn" onClick={() => onOpenSection?.('expenses')}>Open expense</button>
      )}
    </>
  );

  return (
    <div>
      {notice && <div className="form-banner">{notice}</div>}
      <div className="acc-heading">
        <div className="acc-range">
          <button type="button" className="btn-secondary reports-panel__compact-btn" aria-label="Previous month" onClick={() => step(-1)}>‹</button>
          <strong style={{ minWidth: 150, textAlign: 'center' }}>{monthTitle(month)}</strong>
          <button type="button" className="btn-secondary reports-panel__compact-btn" aria-label="Next month" disabled={isCurrent} onClick={() => step(1)}>›</button>
        </div>
        <ExportButtons getTable={getTable} disabled={!rows.length} />
      </div>

      {error ? (
        <div className="dash-card">
          <div className="dash-state">
            <p>{error}</p>
            <button type="button" className="btn-secondary" onClick={refresh}>Try again</button>
          </div>
        </div>
      ) : !sheet ? (
        <div className="dash-card"><div className="dash-state">Loading…</div></div>
      ) : rows.length === 0 ? (
        <p className="inv-panel__hint">No employees on payroll yet. Add them in the Employees tab.</p>
      ) : (
        <>
          <StatRow>
            <Stat label="To pay" value={formatPrice(n(sheet.totals?.payable))} glyph={KpiRupee} />
            <Stat label="Paid" value={formatPrice(n(sheet.totals?.paid))} glyph={KpiCheck} tone={TONE.in} />
            <Stat label="Still to pay" value={formatPrice(n(sheet.totals?.pending))} glyph={KpiClock} tone={TONE.wait} />
          </StatRow>

          <div className="asset-table-wrap acc-ledger-wrap">
            <table className="asset-table finance-table acc-ledger">
              <thead>
                <tr>
                  <th>Employee</th>
                  <th className="is-right">Base</th>
                  <th className="is-right">Bonus</th>
                  <th className="is-right">Deductions</th>
                  <th className="is-right">Advance cut</th>
                  <th className="is-right">Net</th>
                  <th>Status</th>
                  <th aria-label="Actions" />
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => {
                  const [label, tone] = statusOf(r);
                  return (
                    <tr key={r.employeeId}>
                      <td>
                        <div className="acc-person" style={{ border: 0, padding: 0, background: 'none' }}>
                          <Avatar name={r.name} />
                          <div className="acc-person__body">
                            <div className="acc-person__name">{r.name}</div>
                            {advanceDue(r) ? (
                              <div className="acc-person__sub" style={{ color: '#b7791f', fontWeight: 600 }}>Advance {formatPrice(r.advanceOutstanding)} owed</div>
                            ) : r.proratedDays != null ? (
                              <div className="acc-person__sub" style={{ color: '#b7791f', fontWeight: 600 }}>Part month: {r.proratedDays} of {r.daysInMonth} days</div>
                            ) : r.designation ? (
                              <div className="acc-person__sub">{r.designation}</div>
                            ) : null}
                          </div>
                        </div>
                      </td>
                      <td className="is-right">{money(r.baseSalary)}</td>
                      <td className="is-right">{money(r.bonus)}</td>
                      <td className="is-right">{money(r.deductions)}</td>
                      <td className="is-right">{money(r.advanceRecovered)}</td>
                      <td className="is-right acc-strong">{money(r.net)}</td>
                      <td><Pill tone={tone}>{label}</Pill></td>
                      <td><div className="acc-heading__end" style={{ justifyContent: 'flex-end' }}>{actions(r)}</div></td>
                    </tr>
                  );
                })}
              </tbody>
              <tfoot>
                <tr className="acc-total">
                  <td>Total</td>
                  <td colSpan={4} />
                  <td className="is-right">{formatPrice(n(sheet.totals?.payable))}</td>
                  <td colSpan={2} />
                </tr>
              </tfoot>
            </table>
          </div>
          <p className="acc-form__note" style={{ marginTop: 8 }}>
            Net = base + bonus − deductions − advance recovered. Paying books it as an expense under Staff Salaries.
          </p>
        </>
      )}

      {entry && (
        <EntryModal
          key={entry.row.employeeId}
          month={month}
          row={entry.row}
          token={token}
          onClose={() => setEntry(null)}
          onSaved={(res) => {
            const { thenPay, row } = entry;
            setEntry(null);
            refresh();
            if (thenPay) setPay({ entryId: res.entryId, name: row.name, remaining: res.net, savedForPay: false });
          }}
        />
      )}

      {pay && <PayModal key={pay.entryId} pay={pay} token={token} onClose={closePay} />}

      {prompt && (
        <ActionModal
          open
          tone="warning"
          title={`${prompt.name} has an advance`}
          message={`${formatPrice(prompt.advanceOutstanding)} advance is still owed, and this salary does not cut it. Cut it from this salary, or pay the full ${formatPrice(prompt.remaining)} anyway?`}
          confirmLabel="Cut advance"
          cancelLabel="Cancel"
          onConfirm={() => {
            const r = prompt;
            setPrompt(null);
            setEntry({ row: r });
          }}
          onCancel={() => setPrompt(null)}
        >
          <button
            type="button"
            className="btn-secondary"
            onClick={() => {
              const r = prompt;
              setPrompt(null);
              proceedPay(r);
            }}
          >
            Pay in full
          </button>
        </ActionModal>
      )}
    </div>
  );
}

// One month's figures for one employee.
function EntryModal({ month, row, token, onClose, onSaved }) {
  const [base, setBase] = useState(String(row.baseSalary ?? ''));
  const [bonus, setBonus] = useState(n(row.bonus) === 0 ? '' : String(row.bonus));
  const [deductions, setDeductions] = useState(n(row.deductions) === 0 ? '' : String(row.deductions));
  const [notes, setNotes] = useState(row.notes || '');
  const outstanding = n(row.advanceOutstanding);
  const gross = (v) => (num(base) ?? 0) + (num(bonus) ?? 0) - (num(deductions) ?? 0) + (v || 0);
  // Everything owed, but never more than the salary itself.
  const suggested = () => {
    const g = gross();
    return outstanding < g ? outstanding : g > 0 ? g : 0;
  };
  // An advance still owed is cut from the salary unless the user turns it off.
  const [cut, setCut] = useState(row.entryId == null ? outstanding > 0 : n(row.advanceRecovered) > 0);
  const [recovered, setRecovered] = useState(() => (row.entryId != null && n(row.advanceRecovered) > 0 ? String(row.advanceRecovered) : outstanding > 0 && row.entryId == null ? String(Math.max(0, Math.min(outstanding, n(row.baseSalary)))) : ''));
  const cutAmount = cut ? num(recovered) ?? 0 : 0;
  const net = gross() - cutAmount;
  const { busy, error, run } = useSubmit(onSaved);

  const save = () =>
    run(async () => {
      const res = await apiPut(
        `/accounts/payroll/sheet/${row.employeeId}?month=${month}`,
        { baseSalary: num(base) ?? 0, bonus: num(bonus) ?? 0, deductions: num(deductions) ?? 0, advanceRecovered: cutAmount, notes: notes.trim() },
        { token }
      );
      return { entryId: res.entryId, net };
    });

  return (
    <ActionModal open tone="brand" title={`${row.name} · ${monthTitle(month)}`} confirmLabel="Save" busy={busy} error={error} onConfirm={save} onCancel={onClose}>
      <div className="acc-form">
        <Field id="pe-base" label="Base salary"><input id="pe-base" type="number" min="0" step="0.01" value={base} onChange={(e) => setBase(e.target.value)} /></Field>
        <div className="acc-form__row">
          <Field id="pe-bonus" label="Bonus"><input id="pe-bonus" type="number" min="0" step="0.01" placeholder="0" value={bonus} onChange={(e) => setBonus(e.target.value)} /></Field>
          <Field id="pe-ded" label="Deductions"><input id="pe-ded" type="number" min="0" step="0.01" placeholder="0" value={deductions} onChange={(e) => setDeductions(e.target.value)} /></Field>
        </div>
        {(outstanding > 0 || n(row.advanceRecovered) > 0) && (
          <>
            <label className="acc-form__note" style={{ display: 'flex', gap: 8, alignItems: 'center', padding: 10, background: '#fff8e1', borderRadius: 8 }}>
              <input
                type="checkbox"
                checked={cut}
                onChange={(e) => {
                  setCut(e.target.checked);
                  if (e.target.checked && (num(recovered) ?? 0) === 0) setRecovered(String(suggested()));
                }}
              />
              <span>
                <strong>Cut advance from this salary</strong>
                <br />
                {formatPrice(outstanding)} advance still owed
              </span>
            </label>
            {cut && <Field id="pe-cut" label="Amount to cut"><input id="pe-cut" type="number" min="0" step="0.01" value={recovered} onChange={(e) => setRecovered(e.target.value)} /></Field>}
          </>
        )}
        <Field id="pe-notes" label="Note (optional)"><input id="pe-notes" value={notes} onChange={(e) => setNotes(e.target.value)} /></Field>
        <div className="acc-person" style={{ background: 'var(--brand-wash)' }}>
          <span className="acc-person__body">{cutAmount > 0 ? `Salary ${formatPrice(gross())} − advance ${formatPrice(cutAmount)}` : 'Net to pay'}</span>
          <span className="acc-person__end">{formatPrice(net)}</span>
        </div>
      </div>
    </ActionModal>
  );
}

// Pay a salary, all of it or part of it.
function PayModal({ pay, token, onClose }) {
  const [amount, setAmount] = useState(String(pay.remaining));
  const [method, setMethod] = useState('CASH');
  const [date, setDate] = useState(todayIso());
  const [reference, setReference] = useState('');
  const { busy, error, run } = useSubmit(() => onClose(true));

  const save = () =>
    run(() => apiPost(`/accounts/payroll/entries/${pay.entryId}/pay`, { amount: num(amount), paymentMethod: method, paidDate: date, referenceNumber: reference.trim() }, { token }));

  return (
    <ActionModal open tone="success" title={`Pay ${pay.name}`} message={`Left to pay ${formatPrice(pay.remaining)}`} confirmLabel="Pay" busy={busy} error={error} onConfirm={save} onCancel={() => onClose(false)}>
      <div className="acc-form">
        <Field id="pm-amount" label="Amount"><input id="pm-amount" type="number" min="0" step="0.01" value={amount} onChange={(e) => setAmount(e.target.value)} /></Field>
        <MethodSelect value={method} onChange={setMethod} />
        <Field id="pm-date" label="Date"><input id="pm-date" type="date" max={todayIso()} value={date} onChange={(e) => setDate(e.target.value)} /></Field>
        {method !== 'CASH' && <Field id="pm-ref" label="Reference number (optional)"><input id="pm-ref" value={reference} onChange={(e) => setReference(e.target.value)} /></Field>}
      </div>
    </ActionModal>
  );
}

// ---------------------------------------------------------------------------
// Employees
// ---------------------------------------------------------------------------

function EmployeesTab() {
  const token = getSession()?.token;
  const [data, setData] = useState(null);
  const [error, setError] = useState('');
  const [reload, setReload] = useState(0);
  const [form, setForm] = useState(null); // { employee?, suggestion? }
  const [toggling, setToggling] = useState(null); // employee
  const refresh = useCallback(() => setReload((x) => x + 1), []);

  useEffect(() => {
    let ignore = false;
    apiGet('/accounts/payroll/employees', { token })
      .then((res) => {
        if (ignore) return;
        setData(res);
        setError('');
      })
      .catch((err) => !ignore && setError(errorText(err, 'Could not load employees.')));
    return () => {
      ignore = true;
    };
  }, [token, reload]);

  if (error) {
    return (
      <div className="dash-card">
        <div className="dash-state">
          <p>{error}</p>
          <button type="button" className="btn-secondary" onClick={refresh}>Try again</button>
        </div>
      </div>
    );
  }
  if (!data) return <div className="dash-card"><div className="dash-state">Loading…</div></div>;

  return (
    <div>
      <div className="acc-heading">
        <p className="acc-heading__sub">Everyone on your payroll.</p>
        <MotionButton type="button" className="btn-accent btn-sheen" onClick={() => setForm({})}>+ Add employee</MotionButton>
      </div>

      {data.employees.length === 0 && <p className="inv-panel__hint">No employees yet. Add the first person on your payroll.</p>}
      <ul className="acc-people">
        {data.employees.map((e) => (
          <li key={e.id} className="acc-person">
            <Avatar name={e.name} />
            <div className="acc-person__body" style={{ cursor: 'pointer' }} onClick={() => setForm({ employee: e })}>
              <div className="acc-person__name" style={e.isActive ? undefined : { color: 'var(--text-muted)' }}>
                {e.name} {!e.isActive && <Pill>Left</Pill>} {e.userId != null && <Pill tone="info">Login</Pill>}
              </div>
              <div className="acc-person__sub">{[e.designation, e.phone].filter(Boolean).join(' · ')}</div>
            </div>
            <div className="acc-person__end">
              {formatPrice(e.monthlySalary)}
              <div className="acc-person__sub">per month</div>
            </div>
            <button type="button" className="inv-linkbtn" title={e.isActive ? 'Mark as left (pick the last day)' : 'Back on payroll (pick the first day)'} onClick={() => setToggling(e)}>
              {e.isActive ? 'Mark as left' : 'Back on payroll'}
            </button>
          </li>
        ))}
      </ul>

      {data.suggestions.length > 0 && (
        <>
          <p className="acc-form__note" style={{ marginTop: 18 }}><strong>PEOPLE WITH A LOGIN, NOT ON PAYROLL</strong></p>
          <ul className="acc-people">
            {data.suggestions.map((s) => (
              <li key={s.userId} className="acc-person">
                <Avatar name={s.name} />
                <div className="acc-person__body">
                  <div className="acc-person__name">{s.name}</div>
                  <div className="acc-person__sub">{[s.role, s.phone].filter(Boolean).join(' · ')}</div>
                </div>
                <button type="button" className="btn-secondary reports-panel__compact-btn" onClick={() => setForm({ suggestion: s })}>Add to payroll</button>
              </li>
            ))}
          </ul>
        </>
      )}

      {form && (
        <EmployeeModal
          key={form.employee?.id ?? form.suggestion?.userId ?? 'new'}
          employee={form.employee}
          suggestion={form.suggestion}
          token={token}
          onClose={() => setForm(null)}
          onSaved={() => {
            setForm(null);
            refresh();
          }}
        />
      )}
      {toggling && (
        <LeftModal
          employee={toggling}
          token={token}
          onClose={() => setToggling(null)}
          onSaved={() => {
            setToggling(null);
            refresh();
          }}
        />
      )}
    </div>
  );
}

function EmployeeModal({ employee, suggestion, token, onClose, onSaved }) {
  const editing = Boolean(employee);
  const [name, setName] = useState(employee?.name ?? suggestion?.name ?? '');
  const [designation, setDesignation] = useState(employee?.designation ?? suggestion?.role ?? '');
  const [phone, setPhone] = useState(employee?.phone ?? suggestion?.phone ?? '');
  const [salary, setSalary] = useState(n(employee?.monthlySalary) === 0 ? '' : String(employee.monthlySalary));
  const [joined, setJoined] = useState(employee?.joiningDate?.slice(0, 10) || '');
  const { busy, error, run } = useSubmit(onSaved);

  const save = () =>
    run(() => {
      const body = { name: name.trim(), designation: designation.trim(), phone: phone.trim(), monthlySalary: num(salary) ?? 0, ...(joined ? { joiningDate: joined } : {}) };
      return editing
        ? apiPatch(`/accounts/payroll/employees/${employee.id}`, body, { token })
        : apiPost('/accounts/payroll/employees', { ...body, ...(suggestion ? { userId: suggestion.userId } : {}) }, { token });
    });

  return (
    <ActionModal open tone="brand" title={editing ? 'Edit employee' : 'Add employee'} confirmLabel="Save" busy={busy} error={error} dismissOnBackdrop={false} onConfirm={save} onCancel={onClose}>
      <div className="acc-form">
        <Field id="em-name" label="Name"><input id="em-name" value={name} onChange={(e) => setName(e.target.value)} /></Field>
        <Field id="em-role" label="Role"><input id="em-role" placeholder="Cook, housekeeping…" value={designation} onChange={(e) => setDesignation(e.target.value)} /></Field>
        <Field id="em-phone" label="Phone (optional)"><input id="em-phone" type="tel" value={phone} onChange={(e) => setPhone(e.target.value)} /></Field>
        <div className="acc-form__row">
          <Field id="em-salary" label="Monthly salary"><input id="em-salary" type="number" min="0" step="0.01" value={salary} onChange={(e) => setSalary(e.target.value)} /></Field>
          <Field id="em-joined" label="Joined (optional)"><input id="em-joined" type="date" max={todayIso()} value={joined} onChange={(e) => setJoined(e.target.value)} /></Field>
        </div>
      </div>
    </ActionModal>
  );
}

// The real day matters: pay for that month is worked out from it.
function LeftModal({ employee, token, onClose, onSaved }) {
  const [day, setDay] = useState(todayIso());
  const { busy, error, run } = useSubmit(onSaved);
  const save = () =>
    run(() =>
      apiPatch(`/accounts/payroll/employees/${employee.id}`, { isActive: !employee.isActive, [employee.isActive ? 'leftDate' : 'rejoinDate']: day }, { token })
    );
  return (
    <ActionModal
      open
      tone="warning"
      title={employee.isActive ? `Mark ${employee.name} as left` : `${employee.name} is back on payroll`}
      message={employee.isActive ? 'Pick their last day. Pay for that month is worked out from it.' : 'Pick their first day back.'}
      confirmLabel="Save"
      busy={busy}
      error={error}
      onConfirm={save}
      onCancel={onClose}
    >
      <div className="acc-form">
        <Field id="lm-day" label={employee.isActive ? 'Last day' : 'First day'}><input id="lm-day" type="date" max={todayIso()} value={day} onChange={(e) => setDay(e.target.value)} /></Field>
      </div>
    </ActionModal>
  );
}

// ---------------------------------------------------------------------------
// Advances
// ---------------------------------------------------------------------------

function AdvancesTab({ canSettle }) {
  const token = getSession()?.token;
  const [data, setData] = useState(null);
  const [employees, setEmployees] = useState([]);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [reload, setReload] = useState(0);
  const [giving, setGiving] = useState(false);
  const [settling, setSettling] = useState(null);
  const refresh = useCallback(() => setReload((x) => x + 1), []);

  useEffect(() => {
    let ignore = false;
    Promise.all([apiGet('/accounts/payroll/advances', { token }), apiGet('/accounts/payroll/employees', { token })])
      .then(([adv, emp]) => {
        if (ignore) return;
        setData(adv);
        setEmployees((emp.employees || []).filter((e) => e.isActive));
        setError('');
      })
      .catch((err) => !ignore && setError(errorText(err, 'Could not load advances.')));
    return () => {
      ignore = true;
    };
  }, [token, reload]);

  if (error) {
    return (
      <div className="dash-card">
        <div className="dash-state">
          <p>{error}</p>
          <button type="button" className="btn-secondary" onClick={refresh}>Try again</button>
        </div>
      </div>
    );
  }
  if (!data) return <div className="dash-card"><div className="dash-state">Loading…</div></div>;

  const give = () => (employees.length === 0 ? setNotice('Add an employee first.') : setGiving(true));

  return (
    <div>
      {notice && <div className="form-banner form-banner--error">{notice}</div>}
      <div className="acc-heading">
        <p className="acc-heading__sub">An advance is paid out now and can be cut from a later salary.</p>
        <MotionButton type="button" className="btn-accent btn-sheen" onClick={give}>+ Give advance</MotionButton>
      </div>

      {data.advances.length === 0 && <p className="inv-panel__hint">No advances given.</p>}

      {data.summary.length > 0 && (
        <>
          <p className="acc-form__note"><strong>STILL OWED BY STAFF</strong></p>
          <StatRow>
            {data.summary.map((s) => (
              <Stat key={s.employeeId} label={s.employee} value={formatPrice(n(s.outstanding))} glyph={KpiClock} tone={TONE.wait} />
            ))}
          </StatRow>
          <p className="acc-form__note"><strong>ADVANCES GIVEN</strong></p>
        </>
      )}

      <ul className="acc-people">
        {data.advances.map((a) => (
          <li key={a.id} className="acc-person">
            <Avatar name={a.employee} />
            <div className="acc-person__body">
              <div className="acc-person__name">{a.employee}</div>
              <div className="acc-person__sub">{[formatDay(a.date), a.reason].filter(Boolean).join(' · ')}</div>
            </div>
            <div className="acc-person__end">{formatPrice(a.amount)}</div>
            {a.settledKind ? (
              <Pill>{a.settledKind === 'REPAID' ? 'Repaid' : 'Written off'}</Pill>
            ) : (
              canSettle &&
              data.summary.some((s) => s.employeeId === a.employeeId && n(s.outstanding) > 0) && (
                <button type="button" className="btn-secondary reports-panel__compact-btn" onClick={() => setSettling(a)}>Settle</button>
              )
            )}
          </li>
        ))}
      </ul>

      {giving && (
        <AdvanceModal
          employees={employees}
          token={token}
          onClose={() => setGiving(false)}
          onSaved={() => {
            setGiving(false);
            refresh();
          }}
        />
      )}
      {settling && (
        <SettleModal
          advance={settling}
          token={token}
          onClose={() => setSettling(null)}
          onSaved={() => {
            setSettling(null);
            refresh();
          }}
        />
      )}
    </div>
  );
}

function AdvanceModal({ employees, token, onClose, onSaved }) {
  const [employeeId, setEmployeeId] = useState(String(employees[0].id));
  const [amount, setAmount] = useState('');
  const [method, setMethod] = useState('CASH');
  const [date, setDate] = useState(todayIso());
  const [reason, setReason] = useState('');
  const [reference, setReference] = useState('');
  const { busy, error, run } = useSubmit(onSaved);

  const save = () =>
    run(() =>
      apiPost(
        '/accounts/payroll/advances',
        { employeeId: Number(employeeId), amount: num(amount) ?? 0, advanceDate: date, paymentMethod: method, referenceNumber: reference.trim(), reason: reason.trim() },
        { token }
      )
    );

  return (
    <ActionModal open tone="brand" title="Give advance" confirmLabel="Give" busy={busy} error={error} dismissOnBackdrop={false} onConfirm={save} onCancel={onClose}>
      <div className="acc-form">
        <Field id="ad-emp" label="Employee">
          <select id="ad-emp" value={employeeId} onChange={(e) => setEmployeeId(e.target.value)}>
            {employees.map((e) => (
              <option key={e.id} value={e.id}>{e.name}</option>
            ))}
          </select>
        </Field>
        <Field id="ad-amount" label="Amount"><input id="ad-amount" type="number" min="0" step="0.01" value={amount} onChange={(e) => setAmount(e.target.value)} /></Field>
        <div className="acc-form__row">
          <MethodSelect id="ad-method" value={method} onChange={setMethod} />
          <Field id="ad-date" label="Date"><input id="ad-date" type="date" max={todayIso()} value={date} onChange={(e) => setDate(e.target.value)} /></Field>
        </div>
        <Field id="ad-reason" label="Reason (optional)"><input id="ad-reason" value={reason} onChange={(e) => setReason(e.target.value)} /></Field>
        {method !== 'CASH' && <Field id="ad-ref" label="Reference number (optional)"><input id="ad-ref" value={reference} onChange={(e) => setReference(e.target.value)} /></Field>}
      </div>
    </ActionModal>
  );
}

// Closes what is left of an advance without cutting salary.
function SettleModal({ advance, token, onClose, onSaved }) {
  const [kind, setKind] = useState('REPAID');
  const [method, setMethod] = useState('CASH');
  const [date, setDate] = useState(todayIso());
  const { busy, error, run } = useSubmit(onSaved);

  const save = () =>
    run(() => apiPost(`/accounts/payroll/advances/${advance.id}/settle`, { kind, date, ...(kind === 'REPAID' ? { paymentMethod: method } : {}) }, { token }));

  return (
    <ActionModal open tone="warning" title={`Settle advance · ${advance.employee}`} confirmLabel="Settle" busy={busy} error={error} onConfirm={save} onCancel={onClose}>
      <div className="acc-form">
        <Field id="st-kind" label="How was it closed?">
          <select id="st-kind" value={kind} onChange={(e) => setKind(e.target.value)}>
            <option value="REPAID">Repaid in money</option>
            <option value="WRITE_OFF">Write off (becomes a cost)</option>
          </select>
        </Field>
        {kind === 'REPAID' && <MethodSelect id="st-method" value={method} onChange={setMethod} />}
        <Field id="st-date" label="Date"><input id="st-date" type="date" min={String(advance.date).slice(0, 10)} max={todayIso()} value={date} onChange={(e) => setDate(e.target.value)} /></Field>
      </div>
    </ActionModal>
  );
}
