import { useEffect, useState } from 'react';
import { apiGet, apiPost, ApiError } from '../../lib/api';
import { getSession } from '../../lib/auth';
import { readCache, writeCache } from '../../lib/dataCache';
import { stockRows, isLowStock } from './menuStock';
import Req from '../../components/RequiredMark';
import PageLoader from '../../components/PageLoader';
import './forms.css';
import './InventoryPanel.css';

// Piece counts for the menu items that have "Track stock" on. Sold-out and low
// ones sort to the top, since they are why anyone opens this.
const REASONS = {
  SALE: 'Sold',
  CANCEL: 'Cancelled',
  RETURN: 'Returned',
  PURCHASE: 'Stock added',
  ADJUSTMENT: 'Count corrected',
};

const emptyForm = { mode: 'ADD', quantity: '', lowQty: '', note: '' };

export default function ItemStockPanel() {
  const token = getSession()?.token;
  const [sections, setSections] = useState(() => readCache('/menu'));
  const [error, setError] = useState('');
  const [adjusting, setAdjusting] = useState(null);
  const [form, setForm] = useState(emptyForm);
  const [formError, setFormError] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const [history, setHistory] = useState(null);
  const [movements, setMovements] = useState(null);

  const load = () =>
    apiGet('/menu', { token })
      .then((data) => {
        setSections(writeCache('/menu', data.sections));
        setError('');
      })
      .catch((err) => setError(err instanceof ApiError ? err.message : 'Could not load the stock.'));

  useEffect(() => {
    load();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  if (!sections) {
    return error ? (
      <div className="form-banner form-banner--error">{error}</div>
    ) : (
      <PageLoader inline label="Loading item stock" />
    );
  }

  const rank = (row) => (row.stockQty === 0 ? 0 : isLowStock(row) ? 1 : 2);
  const rows = stockRows(sections).sort((a, b) => rank(a) - rank(b) || a.name.localeCompare(b.name));

  const openAdjust = (row) => {
    setAdjusting(row);
    setForm({ ...emptyForm, lowQty: row.lowStockQty ? String(row.lowStockQty) : '' });
    setFormError('');
  };

  const handleAdjust = async (e) => {
    e.preventDefault();
    // Empty "add" is allowed so the low-stock level can be changed on its own.
    const quantity = form.quantity === '' && form.mode === 'ADD' ? 0 : Number(form.quantity);
    const lowQty = form.lowQty === '' ? 0 : Number(form.lowQty);
    if ((form.quantity === '' && form.mode === 'SET') || !Number.isInteger(quantity) || quantity < 0) {
      setFormError('Enter a whole number, 0 or more.');
      return;
    }
    if (!Number.isInteger(lowQty) || lowQty < 0) {
      setFormError('The low-stock level must be a whole number, 0 or more.');
      return;
    }
    setSubmitting(true);
    setFormError('');
    try {
      await apiPost(
        `/menu/items/${adjusting.itemId}/stock`,
        { portionLabel: adjusting.portionLabel, mode: form.mode, quantity, lowQty, note: form.note.trim() },
        { token }
      );
      setAdjusting(null);
      await load();
    } catch (err) {
      setFormError(err instanceof ApiError ? err.message : 'Could not record that. Try again.');
    } finally {
      setSubmitting(false);
    }
  };

  const openHistory = async (row) => {
    setHistory(row);
    setMovements(null);
    try {
      const data = await apiGet(`/menu/stock/movements?itemId=${row.itemId}&portionLabel=${encodeURIComponent(row.portionLabel || '')}`, { token });
      setMovements(data.movements);
    } catch {
      setMovements([]);
    }
  };

  const nextTotal =
    adjusting && form.quantity !== '' && Number.isFinite(Number(form.quantity))
      ? (form.mode === 'ADD' ? adjusting.stockQty : 0) + Number(form.quantity)
      : null;

  return (
    <div className="stock-panel">
      {error && <div className="form-banner form-banner--error">{error}</div>}

      {rows.length === 0 ? (
        <p className="inv-panel__hint">
          No menu item is being counted yet. On the Menu tab, edit an item such as a cold drink or an ice
          cream, turn on <strong>Track stock</strong>, then add its stock here.
        </p>
      ) : (
        <ul className="istock-grid">
          {rows.map((row) => {
            const state = row.stockQty === 0 ? 'out' : isLowStock(row) ? 'low' : 'ok';
            return (
              <li key={row.key} className={`istock-card istock-card--${state}`}>
                <div className="istock-card__top">
                  <div className="istock-card__titles">
                    <span className="istock-card__name">{row.itemName}</span>
                    <span className="istock-card__section">
                      {row.section}
                      {row.portionLabel && <span className="istock-card__size">{row.portionLabel}</span>}
                    </span>
                  </div>
                  <span className={`istock-card__status istock-card__status--${state}`}>
                    {state === 'out' ? 'Sold out' : state === 'low' ? 'Low stock' : 'In stock'}
                  </span>
                </div>

                <div className="istock-card__qty">
                  <span className="istock-card__number">{row.stockQty}</span>
                  <span className="istock-card__unit">pcs</span>
                  {row.lowStockQty > 0 && <span className="istock-card__warn">Warn at {row.lowStockQty}</span>}
                </div>

                <div className="istock-card__actions">
                  <button type="button" className="istock-card__btn istock-card__btn--main" onClick={() => openAdjust(row)}>
                    Stock
                  </button>
                  <button type="button" className="istock-card__btn" onClick={() => openHistory(row)}>
                    History
                  </button>
                </div>
              </li>
            );
          })}
        </ul>
      )}

      {adjusting && (
        <div className="glass-backdrop inv-panel__backdrop" onClick={() => !submitting && setAdjusting(null)}>
          <div
            className="glass-panel inv-panel__modal modal-form__panel"
            role="dialog"
            aria-modal="true"
            aria-labelledby="itemStockTitle"
            onClick={(e) => e.stopPropagation()}
          >
            <form className="modal-form" onSubmit={handleAdjust} noValidate>
              <div className="modal-form__head">
                <div className="modal-form__head-row">
                  <h3 id="itemStockTitle">{adjusting.name}</h3>
                  <button
                    type="button"
                    className="modal-form__close"
                    onClick={() => setAdjusting(null)}
                    disabled={submitting}
                    aria-label="Close"
                  >
                    ×
                  </button>
                </div>
                <p className="modal-form__sub">{adjusting.stockQty} in stock now.</p>
              </div>

              <div className="modal-form__body">
                {formError && <div className="form-banner form-banner--error form-banner--flash">{formError}</div>}

                <div className="inv-mode">
                  <button
                    type="button"
                    className={`inv-mode__option${form.mode === 'ADD' ? ' inv-mode__option--on' : ''}`}
                    onClick={() => setForm((f) => ({ ...f, mode: 'ADD' }))}
                  >
                    <strong>Stock came in</strong>
                    <span>Add to what’s there</span>
                  </button>
                  <button
                    type="button"
                    className={`inv-mode__option${form.mode === 'SET' ? ' inv-mode__option--on' : ''}`}
                    onClick={() => setForm((f) => ({ ...f, mode: 'SET' }))}
                  >
                    <strong>Correct to a counted total</strong>
                    <span>Replace with what you counted</span>
                  </button>
                </div>

                <div className="field">
                  <label htmlFor="itemStockQty">
                    {form.mode === 'ADD' ? 'How many came in' : 'Counted on the shelf'}
                    <Req />
                  </label>
                  <input
                    id="itemStockQty"
                    type="number"
                    min="0"
                    step="1"
                    inputMode="numeric"
                    value={form.quantity}
                    onChange={(e) => setForm((f) => ({ ...f, quantity: e.target.value }))}
                    placeholder="0"
                    autoFocus
                  />
                </div>

                <div className="field">
                  <label htmlFor="itemStockLow">
                    Warn me at or below <span className="field__optional">optional</span>
                  </label>
                  <input
                    id="itemStockLow"
                    type="number"
                    min="0"
                    step="1"
                    inputMode="numeric"
                    value={form.lowQty}
                    onChange={(e) => setForm((f) => ({ ...f, lowQty: e.target.value }))}
                    placeholder="0"
                  />
                </div>

                <div className="field">
                  <label htmlFor="itemStockNote">
                    Note <span className="field__optional">optional</span>
                  </label>
                  <input
                    id="itemStockNote"
                    value={form.note}
                    onChange={(e) => setForm((f) => ({ ...f, note: e.target.value }))}
                    maxLength={200}
                  />
                </div>
              </div>

              <div className="modal-form__foot">
                <div className="modal-form__summary">
                  <span className="modal-form__summary-label">Stock after this</span>
                  <span className="modal-form__summary-value">{nextTotal ?? '—'}</span>
                </div>
                <div className="modal-form__foot-actions stock-foot">
                  <button
                    type="button"
                    className="btn-secondary"
                    onClick={() => setAdjusting(null)}
                    disabled={submitting}
                  >
                    Cancel
                  </button>
                  <button type="submit" className="btn-accent" disabled={submitting}>
                    {submitting ? 'Saving…' : 'Record'}
                  </button>
                </div>
              </div>
            </form>
          </div>
        </div>
      )}

      {history && (
        <div className="glass-backdrop inv-panel__backdrop" onClick={() => setHistory(null)}>
          <div
            className="glass-panel inv-panel__modal inv-panel__modal--wide"
            role="dialog"
            aria-modal="true"
            aria-labelledby="itemHistoryTitle"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="inv-modal__head">
              <div>
                <h3 id="itemHistoryTitle">{history.itemName}{history.portionLabel ? ` · ${history.portionLabel}` : ''}</h3>
                <p className="inv-modal__sub">Latest movements, newest first</p>
              </div>
              <button type="button" className="inv-modal__close" onClick={() => setHistory(null)} aria-label="Close">
                ×
              </button>
            </div>
            <div className="inv-modal__body">
              {movements === null ? (
                <PageLoader inline label="Loading" />
              ) : movements.length === 0 ? (
                <p className="inv-panel__hint">Nothing has moved yet.</p>
              ) : (
                <ul className="inv-ledger">
                  {movements.map((m) => (
                    <li key={m.id} className="inv-ledger__row">
                      <div className="inv-ledger__what">
                        <span className="inv-ledger__reason">{REASONS[m.reason] || m.reason}</span>
                        <span className="inv-ledger__detail">
                          {[
                            m.portionLabel,
                            m.orderNumber != null ? `Order #${m.orderNumber}` : m.note,
                            m.userName,
                          ]
                            .filter(Boolean)
                            .join(' · ') || '—'}
                        </span>
                      </div>
                      <div
                        className={`inv-ledger__change${
                          m.change < 0 ? ' inv-ledger__change--out' : ' inv-ledger__change--in'
                        }`}
                      >
                        {m.change > 0 ? '+' : ''}
                        {m.change}
                      </div>
                      <div className="inv-ledger__balance">{m.balanceAfter} pcs</div>
                      <div className="inv-ledger__when">
                        {new Date(m.createdAt).toLocaleString('en-IN', {
                          day: 'numeric',
                          month: 'short',
                          hour: 'numeric',
                          minute: '2-digit',
                        })}
                      </div>
                    </li>
                  ))}
                </ul>
              )}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
