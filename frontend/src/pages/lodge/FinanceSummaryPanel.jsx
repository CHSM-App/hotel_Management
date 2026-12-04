import { useEffect, useState } from 'react';
import PageLoader from '../../components/PageLoader';
import { ApiError, apiGet } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { profitInsights, percentOf } from '../../lib/reportInsights';
import { formatPrice } from './priceFormat';
import { BarList, CountText, Donut, GroupedBarChart } from './AnalyticsCharts';
import InsightList from './InsightList';
import './AnalyticsCharts.css';

const COLORS = ['var(--brand)', '#2FA0A0', '#7A5FD1', 'var(--accent)', '#C77D3A', '#1d5fa8'];

function Mix({ slices }) {
  const total = slices.reduce((s, x) => s + x.value, 0);
  return (
    <>
      <div style={{ display: 'flex', justifyContent: 'center' }}>
        <Donut slices={slices} centerLabel={formatPrice(total)} centerSub="this period" />
      </div>
      <div className="mix-rows">
        {slices.map((s) => (
          <div className="mix-row" key={s.label}>
            <span className="mix-dot" style={{ background: s.color }} />
            <span className="mix-name">{s.label}</span>
            <span className="mix-val">{formatPrice(s.value)}</span>
            <span className="mix-pct">{percentOf(s.value, total)}%</span>
          </div>
        ))}
      </div>
    </>
  );
}

function Tile({ label, value, sub, tone, primary }) {
  return (
    <div className={`kpi-card${primary ? ' kpi-card--primary' : ''}${tone === 'warn' ? ' kpi-card--warn' : ''}`}>
      <span className="kpi-label">{label}</span>
      <span className="kpi-value"><CountText value={value} /></span>
      {sub && <span className="kpi-sub">{sub}</span>}
    </div>
  );
}

// The Financial report: sales, other income, expenses and profit on one page,
// from the same Profit & Loss figures the P&L page shows. A login without the
// profit permissions still sees what it may (sales and GST) with a note.
export default function FinanceSummaryPanel({ lodge, permissions = [], fromDate, toDate, gst }) {
  const token = getSession()?.token;
  const canProfit = Boolean(lodge?.hasExpenses) && permissions.includes('profitLoss.view') && permissions.includes('expenses.manage');
  const [state, setState] = useState({ key: '', pl: null, history: null, error: '' });
  const key = `${fromDate}|${toDate}`;

  useEffect(() => {
    if (!canProfit || !fromDate || !toDate) return undefined;
    let ignore = false;
    Promise.all([
      apiGet(`/reports/profit-loss?fromDate=${fromDate}&toDate=${toDate}`, { token }),
      apiGet('/reports/profit-loss-history?granularity=month', { token }).catch(() => null),
    ])
      .then(([pl, history]) => !ignore && setState({ key, pl, history, error: '' }))
      .catch((err) => !ignore && setState({ key, pl: null, history: null, error: err instanceof ApiError ? err.message : 'Could not load the financial report.' }));
    return () => {
      ignore = true;
    };
  }, [canProfit, fromDate, toDate, key, token]);

  const gstTotal = gst ? Number(gst.totals.cgstAmount || 0) + Number(gst.totals.sgstAmount || 0) : null;

  if (!canProfit) {
    const sales = gst?.byStream?.totals;
    return (
      <div className="analytics-section">
        <div className="kpi-row">
          {sales && <Tile label="Sales" value={formatPrice(sales.netRevenue)} primary sub="Without tax" />}
          {gstTotal != null && <Tile label="GST in sales" value={formatPrice(gstTotal)} />}
        </div>
        <p className="analytics-empty">Profit figures need the Profit &amp; Loss permission.</p>
      </div>
    );
  }
  if (state.error) return <div className="dash-card"><div className="dash-state">{state.error}</div></div>;
  if (state.key !== key || !state.pl) return <div className="dash-card"><PageLoader inline label="Loading" /></div>;

  const { pl, history } = state;
  const sales = Number(pl.sales || 0);
  const expenses = Number(pl.expenses?.totalExpenses || 0);
  const otherIncome = Number(pl.otherIncome?.totalOtherIncome || 0);
  const net = Number(pl.netProfit || 0);

  const spendSlices = (pl.expenses?.byCategory || []).filter((c) => c.amount > 0).map((c, i) => ({ label: c.categoryName, value: c.amount, color: COLORS[i % COLORS.length] }));
  const incomeSlices = [
    ...(pl.revenue?.byStream?.rows || []).filter((r) => r.netRevenue > 0).map((r) => ({ label: r.label, value: r.netRevenue })),
    ...(Number(pl.revenue?.manualSales) > 0 ? [{ label: 'Sale vouchers', value: Number(pl.revenue.manualSales) }] : []),
    ...(otherIncome > 0 ? [{ label: 'Other income', value: otherIncome }] : []),
  ].map((s, i) => ({ ...s, color: COLORS[i % COLORS.length] }));
  const biggest = [...(pl.expenses?.byCategory || [])].sort((a, b) => b.amount - a.amount).slice(0, 6).map((c) => ({ label: c.categoryName, value: c.amount }));
  const over = (history?.columns || []).slice(-12).map((c) => ({ date: c.fromDate, sales: Number(c.sales || 0), expenses: Number(c.expenses || 0) }));

  return (
    <div className="analytics-section">
      <div className="kpi-row">
        <Tile label={net >= 0 ? 'Net profit' : 'Net loss'} value={formatPrice(Math.abs(net))} primary tone={net < 0 ? 'warn' : undefined} sub={sales > 0 ? `${percentOf(net, sales)}% of sales` : undefined} />
        <Tile label="Sales" value={formatPrice(sales)} sub="Without tax" />
        <Tile label="Other income" value={formatPrice(otherIncome)} />
        <Tile label="Expenses" value={formatPrice(expenses)} tone="warn" />
        <Tile label="Operating profit" value={formatPrice(Number(pl.operatingProfit || 0))} />
        {gstTotal != null && <Tile label="GST in sales" value={formatPrice(gstTotal)} />}
      </div>

      <InsightList items={profitInsights(pl)} heading="What needs a look" />

      <p className="reports-panel__section-label">Where the money went</p>
      <div className="analytics-grid-2">
        <div className="analytics-card">
          <div className="analytics-card-head"><span className="analytics-card-title">Income against spending</span></div>
          <BarList
            rows={[
              { label: 'Sales', value: sales },
              { label: 'Other income', value: otherIncome },
              { label: 'Expenses', value: expenses },
            ].filter((r) => r.value > 0)}
          />
        </div>
        <div className="analytics-card">
          <div className="analytics-card-head"><span className="analytics-card-title">Expenses by category</span></div>
          {spendSlices.length > 0 ? <Mix slices={spendSlices} /> : <p className="analytics-empty">No expenses logged in this period.</p>}
        </div>
        {over.length > 1 && (
          <div className="analytics-card">
            <div className="analytics-card-head">
              <span className="analytics-card-title">Sales and expenses over time</span>
              <div className="analytics-legend">
                <span className="analytics-legend-item"><span className="analytics-legend-dot" style={{ background: 'var(--brand)' }} />Sales</span>
                <span className="analytics-legend-item"><span className="analytics-legend-dot" style={{ background: 'var(--text-muted)' }} />Expenses</span>
              </div>
            </div>
            <GroupedBarChart data={over} seriesAKey="sales" seriesBKey="expenses" formatValue={formatPrice} />
            <div className="analytics-card-meta">By calendar month, the latest 12.</div>
          </div>
        )}
        <div className="analytics-card">
          <div className="analytics-card-head"><span className="analytics-card-title">Where income came from</span></div>
          {incomeSlices.length > 0 ? <Mix slices={incomeSlices} /> : <p className="analytics-empty">No income in this period.</p>}
        </div>
        {biggest.length > 0 && (
          <div className="analytics-card">
            <div className="analytics-card-head"><span className="analytics-card-title">Biggest costs</span></div>
            <BarList rows={biggest} tone="gold" />
          </div>
        )}
      </div>
    </div>
  );
}
