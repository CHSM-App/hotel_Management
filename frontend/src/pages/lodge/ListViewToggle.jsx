// Spreadsheet or cards, for the bills lists.
export default function ListViewToggle({ view, onChange }) {
  return (
    <div className="billing-view-toggle" role="group" aria-label="View">
      {[
        ['sheet', 'Spreadsheet view', <path key="p" d="M3 5h18v14H3zM3 10h18M3 15h18M9 5v14M15 5v14" />],
        ['cards', 'Card view', <path key="p" d="M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z" />],
      ].map(([key, label, icon]) => (
        <button
          key={key}
          type="button"
          className={`billing-view-toggle__btn${view === key ? ' billing-view-toggle__btn--on' : ''}`}
          aria-pressed={view === key}
          aria-label={label}
          title={label}
          onClick={() => onChange(key)}
        >
          <svg viewBox="0 0 24 24" width="17" height="17" fill="none" stroke="currentColor" strokeWidth="2" strokeLinejoin="round" aria-hidden="true">
            {icon}
          </svg>
        </button>
      ))}
    </div>
  );
}
