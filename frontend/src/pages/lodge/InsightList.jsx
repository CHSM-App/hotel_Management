// The findings a report page shows ("what needs a look"): a short list of
// warn / good / info callouts. Empty list renders nothing, so a page can mount
// it unconditionally. Styles are the insight-* rules in AnalyticsCharts.css.
const ICON = {
  warn: (
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M10.29 3.86 1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0Z" /><path d="M12 9v4M12 17h.01" /></svg>
  ),
  good: (
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M22 11.08V12a10 10 0 1 1-5.93-9.14" /><path d="m22 4-10 10-3-3" /></svg>
  ),
  info: (
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><circle cx="12" cy="12" r="10" /><path d="M12 16v-4M12 8h.01" /></svg>
  ),
};

export default function InsightList({ items, heading = 'What needs a look' }) {
  if (!items || items.length === 0) return null;
  return (
    <>
      <p className="reports-panel__section-label">{heading}</p>
      <div className="analytics-card">
        <div className="insight-list">
          {items.map((ins) => (
            <div className={`insight-item insight-item--${ins.tone}`} key={ins.title}>
              <span className="ico">{ICON[ins.tone] || ICON.info}</span>
              <div className="body">
                <strong>{ins.title}</strong>
                <p>{ins.body}</p>
              </div>
            </div>
          ))}
        </div>
      </div>
    </>
  );
}
