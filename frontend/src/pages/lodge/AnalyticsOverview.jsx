import { useEffect, useState } from 'react';
import { formatPrice } from './priceFormat';
import { TrendChart, Donut, BarList, RankList, CountText } from './AnalyticsCharts';
import { apiGet } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { ledgerPath } from '../../lib/accountsApi';
import { channelInfo } from './otaChannels';
import './AnalyticsCharts.css';
import PageLoader from '../../components/PageLoader';
import SalesBySection from './SalesBySection';
import InsightList from './InsightList';

const EVENT_TYPE_LABEL = {
  BIRTHDAY: 'Birthday',
  WEDDING: 'Wedding',
  RECEPTION: 'Reception',
  ENGAGEMENT: 'Engagement',
  CORPORATE: 'Corporate',
  OTHER: 'Other',
};

const PAYMENT_METHOD_LABEL = { CASH: 'Cash', UPI: 'UPI', CARD: 'Card', UNRECORDED: 'Other', ADVANCE: 'Paid by earlier advance', CREDIT: 'On credit' };
const SECTION_COLOR = { ROOM: 'var(--brand)', RESTAURANT: '#2FA0A0', BAR: '#7A5FD1', EVENT: 'var(--accent)', OTHER: '#C77D3A' };
const PAYMENT_METHOD_COLOR = {
  CASH: 'var(--color-success)',
  UPI: 'var(--brand)',
  CARD: 'var(--accent)',
  UNRECORDED: 'var(--border)',
  CREDIT: 'var(--color-warning, #e2a13c)',
  ADVANCE: '#2FA0A0',
};

function pctDelta(current, prior) {
  if (!prior) return null;
  return ((current - prior) / prior) * 100;
}

function DeltaBadge({ current, prior, suffix = 'vs. prior period' }) {
  const delta = pctDelta(current, prior);
  if (delta == null) return <span className="kpi-delta kpi-delta--flat">No prior data</span>;
  const rounded = Math.round(Math.abs(delta) * 10) / 10;
  if (rounded < 0.1) return <span className="kpi-delta kpi-delta--flat">Flat {suffix}</span>;
  const up = delta > 0;
  return (
    <span className={`kpi-delta ${up ? 'kpi-delta--up' : 'kpi-delta--down'}`}>
      <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="3">
        {up ? <path d="M6 15l6-6 6 6" /> : <path d="M6 9l6 6 6-6" />}
      </svg>
      {rounded}% {suffix}
    </span>
  );
}

// Overview's analytics: takes the cross-stream aggregate (/reports/analytics-
// overview) as a prop — ReportsPanel fetches it once and shares it with the
// Functions and Food tabs too — and combines it with the bookings/occupancy/
// gst/events/food reports the panel already has loaded.
export default function AnalyticsOverview({ lodge, bookings, occupancy, gst, events, foodOrders, analytics: data, analyticsError, showComparison = true, view = 'summary', permissions = [], fromDate, toDate, onOpenSection }) {
  const token = getSession()?.token;
  const books = permissions.includes('expenses.manage');
  const canProfit = books && permissions.includes('profitLoss.view') && Boolean(lodge?.hasExpenses);
  const hasChannels = Boolean(lodge?.settings?.channelManager);
  const hasExpenses = Boolean(lodge?.hasExpenses);
  // The same ledgers the Accounts pages show, so a figure here and the page it
  // opens always agree. Only the Summary asks for them, and only a login that
  // can open Accounts.
  const [extra, setExtra] = useState({});
  useEffect(() => {
    if (view !== 'summary' || !fromDate || !toDate) return undefined;
    let ignore = false;
    const get = (path) => apiGet(path, { token }).catch(() => null);
    const range = { from: fromDate, to: toDate };
    Promise.all([
      books ? get(ledgerPath('sales', range)) : null,
      books ? get(ledgerPath('money', range)) : null,
      books && hasExpenses ? get(ledgerPath('expenses', range)) : null,
      canProfit ? get(`/reports/profit-loss?fromDate=${fromDate}&toDate=${toDate}`) : null,
      hasChannels ? get(`/billing/invoices?from=${fromDate}&to=${toDate}`) : null,
    ]).then(([salesBook, moneyBook, expensesBook, pl, inv]) => {
      if (!ignore) setExtra({ key: `${fromDate}|${toDate}`, salesBook, moneyBook, expensesBook, pl, inv });
    });
    return () => {
      ignore = true;
    };
  }, [view, books, canProfit, hasChannels, hasExpenses, fromDate, toDate, token]);
  // A stale answer for another period is worse than none.
  const figures = extra.key === `${fromDate}|${toDate}` ? extra : {};

  const open = (key) => (onOpenSection ? () => onOpenSection(key, { from: fromDate, to: toDate }) : undefined);

  if (analyticsError) {
    return (
      <div className="dash-card">
        <div className="dash-state">{analyticsError}</div>
      </div>
    );
  }

  const ready = data && bookings && occupancy && gst &&
    (!lodge?.hasEvents || events || events === null) &&
    (!lodge?.servesFood || foodOrders || foodOrders === null);

  if (!ready) {
    return (
      <div className="dash-card">
        <PageLoader inline label="Loading" />
      </div>
    );
  }

  // One basis for the headline, the mix, the trend and the comparison: every
  // bill dated in the period (stay, restaurant, bar, function, service), tax
  // included, after discounts.
  const sales = data.salesByStream;
  const totalRevenue = sales.totalBilled;
  const priorTotal = data.priorSalesByStream.totalBilled;
  const cancellationChargesKept = Number(bookings.summary.cancellationChargesKept || 0);

  const roomsUnbilled = Number(bookings.summary.unbilledValue || 0);
  let eventsUnbilled = 0;
  if (lodge?.hasEvents && events) {
    for (const ev of events.events) {
      if (ev.status === 'CANCELLED' || ev.status === 'DRAFT' || ev.invoiceNumber) continue;
      eventsUnbilled += Number(ev.totalAmount || 0);
    }
  }
  const foodUnbilled = lodge?.servesFood && foodOrders ? Number(foodOrders.summary.unbilledDeliveredValue || 0) : 0;
  const totalUnbilled = roomsUnbilled + eventsUnbilled + foodUnbilled;

  const { adr, revpar } = data.roomRate;

  const revenueMixSlices = sales.rows
    .filter((r) => r.billed > 0)
    .map((r) => ({ label: r.label, value: r.billed, color: SECTION_COLOR[r.stream] }));
  const mixTotal = sales.totals.billed;

  const categoryBars = data.revenueByRoomCategory.map((c) => ({ label: c.categoryName, value: c.revenue }));
  const functionTypeBars = data.revenueByFunctionType.map((f) => ({
    label: EVENT_TYPE_LABEL[f.eventType] || f.eventType,
    value: f.revenue,
  }));
  const paymentMixTotal = data.paymentMix.reduce((sum, p) => sum + p.amount, 0);

  // Plain-language flags an owner can act on, derived from figures already
  // on the page rather than a separate rules engine — each one names the
  // number it is talking about so it can be checked against the tiles above.
  const insights = [];
  if (totalUnbilled > 0) {
    insights.push({
      tone: 'warn',
      title: `${formatPrice(totalUnbilled)} sitting unbilled`,
      body: 'Stays, functions or food orders that are complete but have not been converted to a bill yet — worth clearing before the month closes.',
    });
  }
  if (showComparison && totalRevenue > priorTotal && priorTotal > 0) {
    insights.push({
      tone: 'good',
      title: `Billed sales up ${Math.round(((totalRevenue - priorTotal) / priorTotal) * 100)}% on the prior period`,
      body: `${formatPrice(totalRevenue)} billed this period against ${formatPrice(priorTotal)} in the one before it.`,
    });
  } else if (showComparison && priorTotal > 0 && totalRevenue < priorTotal) {
    insights.push({
      tone: 'info',
      title: `Billed sales down ${Math.round(((priorTotal - totalRevenue) / priorTotal) * 100)}% on the prior period`,
      body: `${formatPrice(totalRevenue)} billed this period against ${formatPrice(priorTotal)} in the one before it.`,
    });
  }
  if (data.topGuests.length > 0) {
    const top = data.topGuests[0];
    insights.push({
      tone: 'info',
      title: `${top.guestName} is this period's top guest`,
      body: `${formatPrice(top.totalSpend)} booked value across ${top.bookingCount} ${top.bookingCount === 1 ? 'stay' : 'stays'}.`,
    });
  }

  // Indirect sales: the issued bills of bookings an online platform sent in, by
  // platform. They are part of the total billed, never extra.
  const platforms = {};
  for (const inv of figures.inv?.invoices || []) {
    if (inv.status !== 'ISSUED' || !inv.otaChannel) continue;
    const name = channelInfo(inv.otaChannel).name;
    platforms[name] = (platforms[name] || 0) + Number(inv.totalAmount || 0);
  }
  const platformSlices = Object.entries(platforms).map(([label, value], k) => ({ label, value, color: PLATFORM_COLORS[k % PLATFORM_COLORS.length] }));
  const indirect = figures.inv ? platformSlices.reduce((sum, p) => sum + p.value, 0) : null;

  const direct = figures.salesBook ? Number(figures.salesBook.totals?.all?.amount || 0) : totalRevenue;
  const spent = figures.expensesBook ? Number(figures.expensesBook.totals?.all?.amount || 0) : null;
  const pl = figures.pl;
  const moneyIn = figures.moneyBook ? Number(figures.moneyBook.totals?.all?.in || 0) : null;

  if (spent != null && spent > direct && spent > 0) {
    insights.push({ tone: 'warn', title: 'Spending is ahead of sales', body: `${formatPrice(spent)} spent against ${formatPrice(direct)} sold.` });
  }

  if (view === 'revenue') {
    const earnedBars = sales.rows.filter((r) => r.billed > 0).map((r) => ({ label: r.label, value: r.netRevenue }));
    return (
      <div className="analytics-section">
        <div className="kpi-row">
          <Tile label="Total billed" value={formatPrice(totalRevenue)} primary delta={showComparison ? <DeltaBadge current={totalRevenue} prior={priorTotal} /> : null} sub={`All bills by bill date, tax included${cancellationChargesKept > 0 ? ` · plus ${formatPrice(cancellationChargesKept)} room cancellation charges, not in this figure` : ''}`} onClick={open('acc-sales')} />
          <Tile label="Earned, without tax" value={formatPrice(sales.totals.netRevenue)} tone="good" sub="Before GST and bar tax" />
          <Tile label="GST in sales" value={formatPrice(sales.totals.gst)} sub="Collected on these bills" onClick={open('acc-gst')} />
          {lodge?.hasRooms && <Tile label="Average daily rate" value={formatPrice(adr)} sub="Room only, no tax" />}
          {lodge?.hasRooms && <Tile label="RevPAR" value={formatPrice(revpar)} sub="Per available room-night" />}
        </div>

        <SalesBySection data={sales} />

        <p className="reports-panel__section-label">Where it's coming from</p>
        <div className="analytics-grid-2">
          <div className="analytics-card">
            <div className="analytics-card-head">
              <span className="analytics-card-title">Billed by section</span>
              <span className="analytics-card-meta">{formatPrice(mixTotal)} before round off</span>
            </div>
            <div style={{ display: 'flex', justifyContent: 'center' }}>
              <Donut slices={revenueMixSlices} centerLabel={formatPrice(mixTotal)} centerSub="this period" />
            </div>
            <MixRows slices={revenueMixSlices} total={mixTotal} />
          </div>
          <div className="analytics-card">
            <div className="analytics-card-head"><span className="analytics-card-title">Earned by section, without tax</span></div>
            {earnedBars.length > 0 ? <BarList rows={earnedBars} tone="good" /> : <p className="analytics-empty">Nothing billed in this period.</p>}
          </div>
          {categoryBars.length > 0 && (
            <div className="analytics-card">
              <div className="analytics-card-head"><span className="analytics-card-title">Room sales by category</span></div>
              <BarList rows={categoryBars} />
            </div>
          )}
          {lodge?.hasEvents && functionTypeBars.length > 0 && (
            <div className="analytics-card">
              <div className="analytics-card-head"><span className="analytics-card-title">Top function types</span></div>
              <BarList rows={functionTypeBars} tone="gold" />
            </div>
          )}
        </div>
      </div>
    );
  }

  if (view === 'payments') {
    const guestRows = data.topGuests.slice(0, 8).map((g) => ({
      label: g.guestName || 'A guest',
      sub: `${g.bookingCount} ${g.bookingCount === 1 ? 'stay' : 'stays'} · booked value`,
      value: g.totalSpend,
    }));
    const foodRows = (data.topFoodItems || []).slice(0, 8).map((f) => ({ label: f.itemName, sub: `${f.quantity} sold`, value: f.revenue }));
    const nothing = data.paymentMix.length === 0 && guestRows.length === 0 && foodRows.length === 0;
    return (
      <div className="analytics-section">
        {nothing && <p className="analytics-empty">Nothing billed for these dates.</p>}
        <div className="analytics-grid-3">
          <div className="analytics-card">
            <div className="analytics-card-head"><span className="analytics-card-title">How the bills were settled</span></div>
            {data.paymentMix.length > 0 ? (
              <>
                <div style={{ display: 'flex', height: 20, borderRadius: 7, overflow: 'hidden' }}>
                  {data.paymentMix.map((p) => (
                    <div key={p.method} style={{ width: `${(p.amount / paymentMixTotal) * 100}%`, background: PAYMENT_METHOD_COLOR[p.method] }} />
                  ))}
                </div>
                <div className="mix-rows" style={{ marginTop: 2 }}>
                  {data.paymentMix.map((p) => (
                    <div className="mix-row" key={p.method}>
                      <span className="mix-dot" style={{ background: PAYMENT_METHOD_COLOR[p.method] }} />
                      <span className="mix-name">{PAYMENT_METHOD_LABEL[p.method] || p.method}</span>
                      <span className="mix-val">{formatPrice(p.amount)}</span>
                      <span className="mix-pct">{Math.round((p.amount / paymentMixTotal) * 100)}%</span>
                    </div>
                  ))}
                </div>
              </>
            ) : (
              <p className="analytics-empty">No payments recorded in this period.</p>
            )}
          </div>
          {guestRows.length > 0 && (
            <div className="analytics-card">
              <div className="analytics-card-head"><span className="analytics-card-title">Top guests</span></div>
              <RankList rows={guestRows} />
            </div>
          )}
          {foodRows.length > 0 && (
            <div className="analytics-card">
              <div className="analytics-card-head"><span className="analytics-card-title">Most ordered food</span></div>
              <RankList rows={foodRows} />
            </div>
          )}
        </div>
      </div>
    );
  }

  // Summary
  return (
    <div className="analytics-section">
      <div className="kpi-row">
        <Tile label="Direct sales" value={formatPrice(direct)} primary delta={showComparison && direct === totalRevenue ? <DeltaBadge current={totalRevenue} prior={priorTotal} /> : null} sub={figures.salesBook ? 'Every sale in the Sales register' : 'All bills by bill date, tax included'} onClick={open('acc-sales')} />
        {indirect != null && <Tile label="Indirect sales" value={formatPrice(indirect)} sub="Online bookings, part of direct sales" onClick={open('acc-online')} />}
        {spent != null && <Tile label="Expenses" value={formatPrice(spent)} tone="warn" onClick={open('acc-expenses')} />}
        {pl && <Tile label="Net profit" value={formatPrice(pl.netProfit)} tone={pl.netProfit >= 0 ? 'good' : 'warn'} onClick={open('acc-pnl')} />}
        {moneyIn != null && <Tile label="Money received" value={formatPrice(moneyIn)} tone="good" onClick={open('acc-money')} />}
        {lodge?.hasRooms && (
          <Tile
            label="Occupancy"
            value={`${occupancy.summary.occupancyPercent}%`}
            sub={`${occupancy.summary.occupiedRoomNights} of ${occupancy.summary.totalRoomNights} room-nights sold`}
            meter={Number(occupancy.summary.occupancyPercent) || 0}
            onClick={open('guests')}
          />
        )}
        <Tile label="Not yet billed" value={formatPrice(totalUnbilled)} tone="warn" sub="Follow up before month close" />
      </div>

      <p className="reports-panel__section-label">Sales trend</p>
      <div className="analytics-grid-2">
        <div className="analytics-card">
          <div className="analytics-card-head">
            <span className="analytics-card-title">Daily billed sales</span>
            {showComparison && (
              <div className="analytics-legend">
                <span className="analytics-legend-item"><span className="analytics-legend-dot" style={{ background: 'var(--brand)' }} />This period</span>
                <span className="analytics-legend-item"><span className="analytics-legend-dot" style={{ background: 'var(--border)' }} />Prior period</span>
              </div>
            )}
          </div>
          <TrendChart points={data.dailyTrend} priorPoints={showComparison ? data.priorPeriod.dailyTrend : null} />
          {showComparison && (
            <div className="analytics-card-meta">
              Prior period: {data.priorPeriod.fromDate} to {data.priorPeriod.toDate}, {formatPrice(priorTotal)} billed.
            </div>
          )}
        </div>

        <div className="analytics-card">
          <div className="analytics-card-head">
            <span className="analytics-card-title">Sales mix by section</span>
            <span className="analytics-card-meta">{formatPrice(mixTotal)} before round off</span>
          </div>
          <div style={{ display: 'flex', justifyContent: 'center' }}>
            <Donut slices={revenueMixSlices} centerLabel={formatPrice(mixTotal)} centerSub="this period" />
          </div>
          <MixRows slices={revenueMixSlices} total={mixTotal} />
        </div>
      </div>

      {platformSlices.length > 0 && (
        <div className="analytics-grid-2" style={{ marginTop: 16 }}>
          <div className="analytics-card">
            <div className="analytics-card-head"><span className="analytics-card-title">Indirect sales by platform</span></div>
            <div style={{ display: 'flex', justifyContent: 'center' }}>
              <Donut slices={platformSlices} centerLabel={formatPrice(indirect)} centerSub="online" />
            </div>
            <MixRows slices={platformSlices} total={indirect} />
          </div>
        </div>
      )}

      <InsightList items={insights} heading="What needs a look" />
    </div>
  );
}

const PLATFORM_COLORS = ['var(--brand)', '#2FA0A0', '#7A5FD1', 'var(--accent)', '#C77D3A', '#1d5fa8'];

function MixRows({ slices, total }) {
  return (
    <div className="mix-rows">
      {slices.map((s) => (
        <div className="mix-row" key={s.label}>
          <span className="mix-dot" style={{ background: s.color }} />
          <span className="mix-name">{s.label}</span>
          <span className="mix-val">{formatPrice(s.value)}</span>
          <span className="mix-pct">{total > 0 ? Math.round((s.value / total) * 100) : 0}%</span>
        </div>
      ))}
    </div>
  );
}

// One headline figure. Clickable when it names the page that holds its rows.
function Tile({ label, value, sub, delta, tone, primary, meter, onClick }) {
  const cls = `kpi-card${primary ? ' kpi-card--primary' : ''}${tone === 'warn' ? ' kpi-card--warn' : ''}`;
  const body = (
    <>
      <span className="kpi-label">{label}</span>
      <span className="kpi-value"><CountText value={value} /></span>
      {delta}
      {sub && <span className="kpi-sub">{sub}</span>}
      {meter != null && (
        <div className="kpi-meter" role="img" aria-label={sub || label}>
          <i style={{ width: `${Math.min(100, Math.max(0, meter))}%` }} />
        </div>
      )}
    </>
  );
  return onClick ? (
    <button type="button" className={cls} style={{ textAlign: 'left', cursor: 'pointer', font: 'inherit', border: 0 }} onClick={onClick}>
      {body}
    </button>
  ) : (
    <div className={cls}>{body}</div>
  );
}
