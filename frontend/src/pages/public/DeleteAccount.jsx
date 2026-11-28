import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { apiPost, ApiError } from '../../lib/api';
import './Privacy.css';

const SUPPORT_EMAIL = 'support@vengurlatech.com';
const COMPANY = 'Vengurla Tech Pvt. Ltd';

const EMPTY = { name: '', phone: '', email: '', reason: '', confirm: false, website: '' };

export default function DeleteAccount() {
  const [f, setF] = useState(EMPTY);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [ref, setRef] = useState('');

  useEffect(() => {
    document.title = 'Delete your account · Checkin Karo';
  }, []);

  const set = (k) => (e) =>
    setF({ ...f, [k]: e.target.type === 'checkbox' ? e.target.checked : e.target.value });

  const submit = async (e) => {
    e.preventDefault();
    setBusy(true);
    setError('');
    try {
      const r = await apiPost('/public/account-deletion', f);
      setRef(r.referenceCode);
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Could not send your request. Please try again.');
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="pv">
      <header className="pv-top">
        <div className="pv-top__in">
          <Link to="/login" className="pv-brand" aria-label="Checkin Karo home">
            <img src="/logo.png" alt="" width="36" height="36" />
            <span>Checkin Karo</span>
          </Link>
          <nav className="pv-top__nav" aria-label="Page actions">
            <Link to="/privacy" className="pv-ghost">Privacy Policy</Link>
          </nav>
        </div>
      </header>

      <section className="pv-hero">
        <div className="pv-hero__in">
          <p className="pv-eyebrow">Your data</p>
          <h1>Delete your account</h1>
          <p className="pv-lede">
            Ask us to permanently delete your Checkin Karo staff account and personal data. We
            verify every request and complete it within 30 days.
          </p>
        </div>
      </section>

      <div className="pv-del">
        <main className="pv-del__card" id="account-deletion">
          {ref ? (
            <div role="status">
              <h2>Request received</h2>
              <p>Keep this reference number — quote it if you contact us.</p>
              <p className="pv-del__ref">{ref}</p>
              <p>
                We will verify the request against the phone number you gave, then delete the
                account within 30 days and confirm by phone or email.
              </p>
              <Link to="/privacy" className="pv-button">Back to Privacy Policy</Link>
            </div>
          ) : (
            <>
              <h2>Request deletion</h2>
              <form className="pv-form" onSubmit={submit}>
                <div className="pv-form__row">
                  <label>
                    Full name
                    <input required maxLength={120} value={f.name} onChange={set('name')} autoComplete="name" />
                  </label>
                  <label>
                    Registered phone number
                    <input required type="tel" maxLength={20} value={f.phone} onChange={set('phone')} autoComplete="tel" />
                  </label>
                </div>
                <label>
                  Registered email <small>(optional)</small>
                  <input type="email" maxLength={200} value={f.email} onChange={set('email')} autoComplete="email" />
                </label>
                <label>
                  Reason <small>(optional)</small>
                  <textarea rows={3} maxLength={1000} value={f.reason} onChange={set('reason')} />
                </label>
                {/* Honeypot: hidden from people, filled by bots. */}
                <input
                  className="pv-form__hp"
                  tabIndex={-1}
                  autoComplete="off"
                  aria-hidden="true"
                  value={f.website}
                  onChange={set('website')}
                />
                <label className="pv-form__check">
                  <input required type="checkbox" checked={f.confirm} onChange={set('confirm')} />
                  <span>I understand this permanently deletes my account and cannot be undone.</span>
                </label>
                {error && <p className="pv-form__error" role="alert">{error}</p>}
                <button type="submit" className="pv-button pv-form__submit" disabled={busy}>
                  {busy ? 'Sending…' : 'Submit deletion request'}
                </button>
              </form>
            </>
          )}
        </main>

        <aside className="pv-del__side">
          <h3>What happens next</h3>
          <ol>
            <li>We verify the request against the phone number you registered.</li>
            <li>Your account and personal data are deleted within 30 days.</li>
            <li>You get a confirmation by phone or email.</li>
          </ol>
          <h3>What we may keep</h3>
          <p>
            Records we are legally required to retain — such as billing and tax records, or guest
            register data — are kept only as long as the law requires, then deleted. Guests should
            contact the property they stayed at; we will forward requests we receive.
          </p>
          <p>
            Prefer email? Write to{' '}
            <a href={`mailto:${SUPPORT_EMAIL}?subject=Account%20deletion%20request`}>{SUPPORT_EMAIL}</a>.
          </p>
        </aside>
      </div>

      <footer className="pv-foot">
        <p className="pv-foot__fine">
          &copy; {new Date().getFullYear()} {COMPANY}. All rights reserved. &middot;{' '}
          <Link to="/privacy">Privacy Policy</Link>
        </p>
      </footer>
    </div>
  );
}
