import { useEffect, useMemo, useState } from 'react';
import { Link } from 'react-router-dom';
import './Privacy.css';

const SUPPORT_EMAIL = 'support@vengurlatech.com';
const COMPANY = 'Vengurla Tech Pvt. Ltd';
const PHONES = [
  ['+91 94222 29951', '+919422229951'],
  ['+91 70307 29951', '+917030729951'],
];

const TOPICS = [
  {
    title: 'Getting started',
    items: [
      ['How do I get an account?', 'Accounts are created for your property by our team. Call us for a free demo, and we will set up your property, rooms and staff logins.'],
      ['How do I sign in?', 'Open the app or the website, go to Sign in and enter the phone number and password your property owner set for you.'],
      ['I forgot my password', 'Choose "Forgot password" on the sign-in screen and follow the steps to verify with a one-time code sent to your registered phone. If you no longer have that phone, contact us.'],
      ['Which devices can I use?', 'Checkin Karo works in any modern web browser, and has apps for Android, iOS and Windows.'],
    ],
  },
  {
    title: 'Bookings & billing',
    items: [
      ['Where do I see which rooms are free?', 'The booking chart shows every room by date, so you can see what is vacant, booked or occupied at a glance.'],
      ['Can I print or share a bill?', 'Yes. Open the booking or bill and use the print or share option to send it to the guest, for example on WhatsApp.'],
      ['Who can see rates, bills and reports?', 'What each person sees depends on their role. The property owner controls roles and permissions under staff settings.'],
    ],
  },
  {
    title: 'Food ordering & guests',
    items: [
      ['How do guests order food?', 'Guests scan the QR code in their room or on their table, then place the order on their own phone. Room orders use the PIN given at check-in.'],
      ['A guest cannot place an order', 'Check that they entered the right room number and PIN. After several wrong attempts the room is locked for a short time; try again later or ask reception.'],
    ],
  },
  {
    title: 'Your data & privacy',
    items: [
      ['How is my data protected?', 'Read how we collect, use and protect information in our Privacy Policy.', '/privacy', 'Privacy Policy'],
      ['How do I delete my account?', 'Submit a request on the account deletion page. We verify it and delete the account and personal data within 30 days, except records the law requires us to keep.', '/delete-account', 'Request deletion'],
    ],
  },
];

const matches = (q, ...parts) => parts.some((p) => p && p.toLowerCase().includes(q));

export default function HelpCenter() {
  const [q, setQ] = useState('');

  useEffect(() => {
    document.title = 'Help Center · Checkin Karo';
  }, []);

  const topics = useMemo(() => {
    const needle = q.trim().toLowerCase();
    if (!needle) return TOPICS;
    return TOPICS.map((t) => ({
      ...t,
      items: t.items.filter(([question, answer]) => matches(needle, question, answer)),
    })).filter((t) => t.items.length);
  }, [q]);

  return (
    <div className="pv">
      <header className="pv-top">
        <div className="pv-top__in">
          <Link to="/login" className="pv-brand" aria-label="Checkin Karo home">
            <img src="/logo.png" alt="" width="36" height="36" />
            <span>Checkin Karo</span>
          </Link>
          <nav className="pv-top__nav" aria-label="Page actions">
            <Link to="/login" className="pv-ghost">Sign in</Link>
          </nav>
        </div>
      </header>

      <section className="pv-hero">
        <div className="pv-hero__in">
          <p className="pv-eyebrow">Support</p>
          <h1>Help Center</h1>
          <p className="pv-lede">Answers to common questions about Checkin Karo, and how to reach us.</p>
          <input
            type="search"
            className="pv-help__search"
            placeholder="Search help…"
            aria-label="Search help"
            value={q}
            onChange={(e) => setQ(e.target.value)}
          />
        </div>
      </section>

      <div className="pv-help">
        <main className="pv-help__topics">
          {topics.length === 0 && (
            <p className="pv-help__empty">
              Nothing matched “{q}”. Try another word, or contact us below.
            </p>
          )}
          {topics.map((t) => (
            <section key={t.title} className="pv-help__topic">
              <h2>{t.title}</h2>
              {t.items.map(([question, answer, to, cta]) => (
                <details key={question} className="pv-help__item" open={q ? true : undefined}>
                  <summary>{question}</summary>
                  <p>{answer}</p>
                  {to && <Link to={to}>{cta} →</Link>}
                </details>
              ))}
            </section>
          ))}
        </main>

        <aside className="pv-del__side">
          <h3>Still need help?</h3>
          <p>Our team will get back to you. Call us, or write to:</p>
          <p>
            <a href={`mailto:${SUPPORT_EMAIL}?subject=Help%20request`}>{SUPPORT_EMAIL}</a>
          </p>
          <ul className="pv-help__phones">
            {PHONES.map(([label, tel]) => (
              <li key={tel}><a href={`tel:${tel}`}>{label}</a></li>
            ))}
          </ul>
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
