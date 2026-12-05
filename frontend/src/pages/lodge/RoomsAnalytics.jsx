import { useEffect, useState } from 'react';
import { apiGet, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { formatPrice } from './priceFormat';
import { TrendChart, BarList, CountText } from './AnalyticsCharts';
import './AnalyticsCharts.css';
import PageLoader from '../../components/PageLoader';

// Sits above the existing booking register on the Bookings tab: the figures
// a register alone can't answer without an owner doing the arithmetic by
// hand — RevPAR, average stay length, cancellation rate, an occupancy trend,
// and how occupancy splits by room category.
export default function RoomsAnalytics({ fromDate, toDate, validRange, bookings, children }) {
  const session = getSession();
  const token = session?.token;

  const [data, setData] = useState(null);
  const [error, setError] = useState('');

  useEffect(() => {
    if (!validRange) return;
    setData(null);
    setError('');
    apiGet(`/reports/rooms-analytics?fromDate=${fromDate}&toDate=${toDate}`, { token })
      .then((d) => setData(d))
      .catch((err) => setError(err instanceof ApiError ? err.message : 'Could not load room analytics.'));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [fromDate, toDate]);

  if (error) {
    return (
      <div className="dash-card">
        <div className="dash-state">{error}</div>
      </div>
    );
  }

  if (!data || !bookings) {
    return (
      <div className="dash-card">
        <PageLoader inline label="Loading" />
      </div>
    );
  }

  // An advance on a stay the guest has arrived for is revenue already earned; one for a
  // guest still to arrive (BOOKED) is not. Billed stays are already in billedAmount (no double count).
  const advanceOnUnbilled = bookings.bookings
    .filter((b) => (b.status === 'CHECKED_IN' || b.status === 'CHECKED_OUT') && b.billedAmount == null)
    .reduce((s, b) => s + Number(b.advanceAmount || 0), 0);
  const totalReceived = bookings.summary.totalCashReceived ?? bookings.summary.collections.totalCollected;
  const categoryRows = data.occupancyByCategory.map((c) => ({ label: c.categoryName, value: c.occupancyPercent }));

  return (
    <div className="analytics-section">
      {/* Owner view: total sales headline first, RevPAR right below it. */}
      <div className="kpi-row">
        <div className="kpi-card kpi-card--primary">
          <span className="kpi-label">Total room sales</span>
          <span className="kpi-value"><CountText value={formatPrice(bookings.summary.billedAmount + advanceOnUnbilled)} /></span>
          <span className="kpi-sub">Final bills {formatPrice(bookings.summary.billedAmount)}</span>
          <span className="kpi-sub">+ Advance on stays not yet billed {formatPrice(advanceOnUnbilled)}</span>
          <span className="kpi-sub">
            <strong>{formatPrice(totalReceived)}</strong> actually received in hand
          </span>
        </div>
      </div>
      <div className="kpi-row">
        <div className="kpi-card">
          <span className="kpi-label">RevPAR</span>
          <span className="kpi-value"><CountText value={formatPrice(data.revpar)} /></span>
          <span className="kpi-sub">Revenue per available room-night</span>
        </div>
        <div className="kpi-card">
          <span className="kpi-label">Cancellation rate</span>
          <span className="kpi-value"><CountText value={`${data.cancellationRate}%`} /></span>
          <span className="kpi-sub">{bookings.summary.byStatus.CANCELLED || 0} cancelled</span>
        </div>
      </div>

      {/* All stat cards sit together at the top; charts follow. */}
      {children}

      <p className="reports-panel__section-label">Occupancy trend</p>
      <div className="analytics-card">
        <div className="analytics-card-head">
          <span className="analytics-card-title">Occupancy % across the period</span>
        </div>
        <TrendChart
          points={data.occupancyTrend}
          valueKey="occupancyPercent"
          formatValue={(v) => `${Math.round(v)}%`}
        />
      </div>

      {categoryRows.length > 0 && (
        <>
          <p className="reports-panel__section-label">Occupancy by room category</p>
          <div className="analytics-card">
            <BarList rows={categoryRows} formatValue={(v) => `${Math.round(v)}%`} />
          </div>
        </>
      )}
    </div>
  );
}
