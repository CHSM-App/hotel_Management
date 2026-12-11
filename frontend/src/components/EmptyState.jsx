import './EmptyState.css';

// A tab with nothing in it yet: icon, title, one line of help, the next step(s)
// as children. Sits inside a .dash-card (or anything else) — it draws no card.
export default function EmptyState({ icon, title, children, actions }) {
  return (
    <div className="empty-state">
      {icon && <div className="empty-state__icon" aria-hidden="true">{icon}</div>}
      <h3 className="empty-state__title">{title}</h3>
      {children && <p className="empty-state__text">{children}</p>}
      {actions && <div className="empty-state__actions">{actions}</div>}
    </div>
  );
}
