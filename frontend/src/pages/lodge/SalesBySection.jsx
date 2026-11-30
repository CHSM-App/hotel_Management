import { formatPrice } from './priceFormat';

// "Where did the money come from": Room, Restaurant, Bar, Events and Other
// services side by side. The same table on Overview, Tax & GST and Profit &
// Loss, fed by the same server calculation, so the three always agree.
export default function SalesBySection({ data, title = 'Sales by section', note }) {
  if (!data) return null;
  const rows = data.rows.filter((r) => r.bills > 0);
  const money = (v) => formatPrice(v);
  const cells = (r) => (
    <>
      <td className="dash-table__num">{r.bills}</td>
      <td className="dash-table__num">{money(r.taxable)}</td>
      <td className="dash-table__num">{money(r.gst)}</td>
      <td className="dash-table__num">{money(r.nonGst)}</td>
      <td className="dash-table__num"><b>{money(r.billed)}</b></td>
      <td className="dash-table__num">{money(r.netRevenue)}</td>
    </>
  );
  return (
    <>
      <p className="reports-panel__section-label">{title}</p>
      <div className="dash-card">
        {rows.length === 0 ? (
          <div className="dash-state">No bills issued in this period.</div>
        ) : (
          <div className="dash-table-scroll">
            <table className="dash-table">
              <thead>
                <tr>
                  <th>Section</th>
                  <th className="dash-table__num">Bills</th>
                  <th className="dash-table__num">Taxable value</th>
                  <th className="dash-table__num">GST</th>
                  <th className="dash-table__num">Liquor / drinks (non-GST)</th>
                  <th className="dash-table__num">Total billed</th>
                  <th className="dash-table__num">Earned (without tax)</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={r.stream}>
                    <td>{r.label}</td>
                    {cells(r)}
                  </tr>
                ))}
                <tr>
                  <td><b>All sections</b></td>
                  {cells(data.totals)}
                </tr>
                {data.roundOff !== 0 && (
                  <tr>
                    <td colSpan={5}>Round off on bills</td>
                    <td className="dash-table__num">{money(data.roundOff)}</td>
                    <td />
                  </tr>
                )}
                <tr>
                  <td colSpan={5}><b>Total of all bills</b></td>
                  <td className="dash-table__num"><b>{money(data.totalBilled)}</b></td>
                  <td />
                </tr>
              </tbody>
            </table>
          </div>
        )}
        <div className="analytics-card-meta">
          {note ||
            'Counted by bill date. One bill can cover several sections, so section bill counts can add to more than the total. Taxable value + GST + liquor/drinks = total billed. "Earned" removes GST and the bar tax.'}
        </div>
      </div>
    </>
  );
}
