import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import './Privacy.css';

const EFFECTIVE_DATE = 'November 28, 2026';
const VERSION = '3.0';
const SUPPORT_EMAIL = 'support@vengurlatech.com';
const COMPANY = 'Vengurla Tech Pvt. Ltd';
// Statutory response window for privacy requests and grievances.
const RESPONSE_DAYS = 30;

const ICONS = {
  mail: ['M4 4h16a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z', 'm22 7-8.97 5.7a1.94 1.94 0 0 1-2.06 0L2 7'],
  back: ['m12 19-7-7 7-7', 'M19 12H5'],
  list: ['M8 6h13', 'M8 12h13', 'M8 18h13', 'M3 6h.01', 'M3 12h.01', 'M3 18h.01'],
};

function Icon({ name, size = 20 }) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.8"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      {ICONS[name].map((d) => (
        <path key={d} d={d} />
      ))}
    </svg>
  );
}

const SECTIONS = [
  {
    id: 'overview',
    title: 'Overview',
    body: (
      <>
        <p>
          This Privacy Policy describes how {COMPANY} (&ldquo;we&rdquo;, &ldquo;us&rdquo;,
          &ldquo;our&rdquo;) collects, uses, stores, shares and protects information through
          the <strong>Checkin Karo</strong> hotel and lodge management platform (the
          &ldquo;Service&rdquo;), made up of the web application and the companion Android,
          iOS and Windows apps used by property staff (together, the &ldquo;App&rdquo;). By
          using the Service, you agree to the practices described here. If you do not agree,
          please do not use the Service.
        </p>
        <p>This policy applies when you:</p>
        <ul>
          <li>visit <a href="https://checkinkaro.com/">checkinkaro.com</a> or the Service at hotel.vengurlatech.com;</li>
          <li>download and use the Checkin Karo mobile or desktop application; or</li>
          <li>contact us about the Service, including by email.</li>
        </ul>
        <p>
          We collect personal information only from you and from the Property you belong to
          or stay at. We do not collect information about you from other third parties.
        </p>
      </>
    ),
  },
  {
    id: 'who-we-are',
    title: 'Who this applies to',
    body: (
      <>
        <p>The Service processes data about two groups of people:</p>
        <ul>
          <li>
            <strong>Staff users</strong> &mdash; property owners, receptionists, kitchen and other
            staff who hold a login, provisioned by their property.
          </li>
          <li>
            <strong>Guests</strong> &mdash; people who stay at, or place orders with, a property
            that uses the Service. Guests do not hold an account; their data is entered by
            property staff during a booking, check-in or order, or by the guest on a public
            order or feedback page.
          </li>
        </ul>
        <p>
          Each hotel or lodge (&ldquo;Property&rdquo;) is the <strong>Data Fiduciary</strong>{' '}
          (data controller) for its guests&rsquo; personal data. {COMPANY} acts as its{' '}
          <strong>Data Processor</strong>, providing the software the Property uses to record
          and manage that data. For staff-account data, {COMPANY} and the Property that
          provisions the account are jointly Data Fiduciaries. The Property is responsible for
          giving its guests notice and obtaining their consent when it collects their data.
          &ldquo;Data Principal&rdquo; means the person the data is about.
        </p>
      </>
    ),
  },
  {
    id: 'data-we-collect',
    title: 'Data we collect',
    body: (
      <>
        <h3>Staff account data</h3>
        <ul>
          <li>Name, phone number (the primary login identifier) and email (optional).</li>
          <li>Password, stored only as a salted, irreversible hash. We cannot view it.</li>
          <li>Role and permissions within the Property, and account status.</li>
        </ul>

        <h3>Guest data entered by Property staff</h3>
        <ul>
          <li>Guest name and phone number.</li>
          <li>
            Government ID details for check-in and KYC: ID type, and either a typed ID number
            (for example Aadhaar, passport, driving licence) or a scanned or photographed copy.
            Providing an ID is voluntary on your part where the law does not require one; you
            may offer another accepted ID, and an Aadhaar number may be masked. We do not use
            Aadhaar to authenticate anyone.
          </li>
          <li>Number of occupants, including whether an occupant is a child (for pricing and occupancy records only).</li>
          <li>Booking details: dates, room, rate, advance amount, payment method (cash, UPI, card) and a payment reference number.</li>
          <li>Food and room-service orders placed during the stay, and a food PIN used to authenticate them.</li>
        </ul>
        <p className="pv-note">
          We do not collect or store card numbers, CVV or other card credentials. Card and UPI
          payments happen outside the Service; we only record that a payment was made and its
          reference number, for the Property&rsquo;s own bookkeeping.
        </p>

        <h3>Data guests enter themselves</h3>
        <p>
          A Property may give guests a QR code or link to order food or leave feedback without
          an account. Through those pages we receive the room or table reference, the 4-digit
          food PIN, the items and notes in the order, and any feedback or rating the guest
          writes. We use it only to deliver the order and show it to that Property.
        </p>

        <h3>Property and business data</h3>
        <ul>
          <li>Property name, address and map coordinates (shown on the Property&rsquo;s public page).</li>
          <li>Menus, room and asset details, vendor contacts, staff rosters, expenses and income records.</li>
          <li>Photographs of rooms, venues and menu items, and the Property&rsquo;s logo, uploaded by staff.</li>
        </ul>

        <h3>Technical data</h3>
        <ul>
          <li>Login session tokens that keep you signed in (see Section 8).</li>
          <li>
            A push-notification token for your phone, so we can alert you to new bookings,
            orders and housekeeping tasks. It is removed when you sign out.
          </li>
          <li>Basic activity logs, such as sign-in times, used to secure accounts and diagnose problems.</li>
          <li>
            The web app keeps your session in your browser&rsquo;s local storage, and the mobile
            and desktop apps keep a copy of recent desk data on the device so they work briefly
            offline. We do not use tracking or advertising cookies.
          </li>
        </ul>
        <p>
          We do not use analytics, advertising or crash-reporting SDKs, and we do not serve ads
          or sell data to advertisers.
        </p>

        <h3>Sensitive information</h3>
        <p>
          Some of this data is sensitive: government ID numbers and photographs, and financial
          records such as payment amounts and reference numbers. We process it only where needed
          to provide the Service or comply with law, and with the consent of the person it
          relates to (given by the guest to the Property at check-in, or by staff when they use
          the Service).
        </p>
      </>
    ),
  },
  {
    id: 'how-we-use',
    title: 'How we use data',
    body: (
      <ul>
        <li>To operate core features: bookings, check-in and KYC records, billing, food orders, staff and asset management.</li>
        <li>To authenticate staff logins and enforce role-based access within a Property.</li>
        <li>To send booking confirmations, bill-share links and one-time passcodes (OTPs) for password resets, by SMS or WhatsApp.</li>
        <li>To generate reports (such as income and occupancy) for the Property&rsquo;s own management.</li>
        <li>To maintain the security, integrity and availability of the Service.</li>
        <li>To comply with legal obligations, such as keeping guest-register records where local law requires.</li>
      </ul>
    ),
  },
  {
    id: 'legal-basis',
    title: 'Legal basis for processing',
    body: (
      <>
        <p>
          Under India&rsquo;s Digital Personal Data Protection Act, 2023 (DPDP Act) we process
          personal data on the basis of the Data Principal&rsquo;s <strong>consent</strong>, or
          for a <strong>certain legitimate use</strong> the Act allows. Where the GDPR or
          similar law applies, we rely on the equivalent grounds below.
        </p>
        <ul>
          <li><strong>Consent</strong> &mdash; given by a guest to the Property at check-in, or by staff when they accept this policy. It is free, specific and can be withdrawn as easily as it was given (Section 10).</li>
          <li><strong>Legal obligation</strong> &mdash; keeping guest ID and register data as hospitality, tourism, tax or police rules require.</li>
          <li><strong>Contract</strong> &mdash; processing is necessary to provide the booking or hospitality service requested.</li>
          <li><strong>Legitimate interests</strong> &mdash; securing accounts and preventing fraud and misuse.</li>
        </ul>
        <p>
          No decision about any person is made solely by automated means. The ID scan
          (Section 7) only suggests text that staff review.
        </p>
      </>
    ),
  },
  {
    id: 'sharing',
    title: 'Sharing & third parties',
    body: (
      <>
        <p>We do not sell personal data. We share it only as follows:</p>
        <ul>
          <li><strong>Within a Property</strong> &mdash; staff of the same Property see guest and booking data relevant to their role.</li>
          <li>
            <strong>Messaging provider</strong> &mdash; guest phone numbers and booking or billing
            details (confirmations, bill-share links) and staff OTP codes are sent through a
            third-party delivery provider, which passes WhatsApp messages to WhatsApp (Meta), strictly
            to deliver that message. A Property must have a guest&rsquo;s permission before
            messaging them.
          </li>
          <li>
            <strong>AI provider</strong> &mdash; when staff use the optional ID scan, the ID
            photographs are sent to Anthropic, PBC (the Claude API) to read them. See Section 7.
          </li>
          <li><strong>Hosting and infrastructure</strong> &mdash; data is stored on secured servers operated by our hosting and database provider, solely to run the Service.</li>
          <li>
            <strong>Legal requirements</strong> &mdash; we may disclose data if required by law or a
            valid request from a government or law-enforcement authority (for example guest-register
            and police reporting, Form C for foreign guests, tax and GST inspection, or a court
            order). Where the law permits, we will tell the affected person.
          </li>
          <li><strong>Business transfers</strong> &mdash; if {COMPANY} is involved in a merger, acquisition or asset sale, data may be transferred as part of it, subject to this policy.</li>
        </ul>

        <div className="pv-table-wrap">
          <table className="pv-table">
            <caption>Our current service providers (sub-processors)</caption>
            <thead>
              <tr><th scope="col">Provider</th><th scope="col">What it does</th><th scope="col">Location</th></tr>
            </thead>
            <tbody>
              <tr><th scope="row">Hosting and database</th><td>Stores all Service data</td><td>India</td></tr>
              <tr><th scope="row">SMSala / WhatsApp (Meta)</th><td>Delivers messages and OTPs; receives phone numbers and message text</td><td>As operated by the provider</td></tr>
              <tr><th scope="row">Google (Firebase Cloud Messaging)</th><td>Delivers push notifications to staff phones; receives the device token and the alert text</td><td>As operated by the provider</td></tr>
              <tr><th scope="row">Anthropic, PBC</th><td>Reads ID photos for the optional ID scan</td><td>United States</td></tr>
            </tbody>
          </table>
        </div>
        <p>We will update this list if a provider changes, and require each one to protect the data.</p>
        <p>
          Staff must use guest data only for the Property&rsquo;s lawful hospitality purposes,
          keep their password secret, and collect IDs only with the guest&rsquo;s consent.
        </p>
      </>
    ),
  },
  {
    id: 'ai',
    title: 'AI-powered features',
    body: (
      <>
        <p>
          The Service has one AI-powered feature: <strong>ID scan</strong>. It is optional,
          switched on per Property, and runs only when a staff member chooses to scan a
          guest&rsquo;s ID card during a booking.
        </p>
        <ul>
          <li><strong>What is sent:</strong> the ID photographs the staff member selects (resized first), and an instruction to read the name, ID type and ID number.</li>
          <li><strong>Who processes it:</strong> Anthropic, PBC, through its Claude API, which returns the text it read. We send only these photographs and that instruction.</li>
          <li><strong>Your control:</strong> the result is a suggestion that staff review and correct before saving. A Property can turn the feature off, and a guest can ask for their ID to be typed in by staff instead.</li>
          <li><strong>Use of data:</strong> we do not use guest data to train AI models of our own. The provider handles API data under its own terms and privacy policy.</li>
          <li><strong>Transfer outside India:</strong> these photographs are processed on servers in the United States. We send them only for the scan, and the DPDP Act permits transfers to countries the Government has not restricted.</li>
        </ul>
        <p>Do not use the feature in a way that breaches the AI provider&rsquo;s usage policies.</p>
      </>
    ),
  },
  {
    id: 'storage-security',
    title: 'Storage & security',
    body: (
      <>
        <ul>
          <li>Passwords are stored as irreversible salted hashes, never in plain text.</li>
          <li>ID-proof documents are kept on access-controlled servers with randomized, non-guessable filenames and can be retrieved only through authenticated staff requests. They are not publicly accessible.</li>
          <li>The web app keeps your session in your browser&rsquo;s local storage; the mobile app keeps it in the device&rsquo;s secure hardware-backed keystore. Signing out clears it.</li>
          <li>Data travels over encrypted HTTPS, and access inside a Property is limited by role.</li>
          <li>We restrict access to personal data to staff and systems that need it to operate the Service.</li>
          <li>
            No method of transmission or storage is 100% secure. We use appropriate technical
            and organisational measures, but cannot promise that hackers or other unauthorised
            parties will never defeat them. Please use a strong password and keep your devices
            locked.
          </li>
        </ul>
        <div className="pv-callout">
          <strong>If a breach happens:</strong> we will report it to the Data Protection Board of
          India and to CERT-In within the time the law sets (CERT-In: 6 hours), and tell each
          affected person what happened, what data was involved, what we are doing, and what they
          can do.
        </div>
      </>
    ),
  },
  {
    id: 'retention',
    title: 'Data retention',
    body: (
      <>
        <div className="pv-table-wrap">
          <table className="pv-table">
            <caption>How long we keep each kind of data</caption>
            <thead>
              <tr><th scope="col">Data</th><th scope="col">Kept for</th></tr>
            </thead>
            <tbody>
              <tr><th scope="row">Staff account data</th><td>While the account is active; deleted on request or when the Property closes, within {RESPONSE_DAYS} days</td></tr>
              <tr><th scope="row">Bills, receipts and accounting records</th><td>Up to 8 years, as tax and company law require</td></tr>
              <tr><th scope="row">Guest register and ID details or photos</th><td>For the period guest-register rules require, then deleted or anonymised</td></tr>
              <tr><th scope="row">Security and access logs</th><td>At least 180 days, as CERT-In directions require</td></tr>
              <tr><th scope="row">Backups</th><td>A short rolling period, then overwritten</td></tr>
            </tbody>
          </table>
        </div>
        <p>
          Beyond these periods we keep data only as needed to resolve disputes and enforce our
          agreements. A Property may request deletion of its data at any time, subject to those
          legal retention obligations. Staff accounts are deactivated by their Property admin
          when no longer needed.
        </p>
        <p>
          When we have no ongoing legitimate need to process data, we delete or anonymise it. If
          that is not immediately possible (for example, it sits in backups), we store it
          securely and isolate it from further use until deletion is possible.
        </p>
      </>
    ),
  },
  {
    id: 'rights',
    title: 'Your rights',
    body: (
      <>
        <p>
          Subject to applicable law (including India&rsquo;s DPDP Act, and GDPR or CCPA where
          they apply), you may have the right to:
        </p>
        <ul>
          <li>Access the personal data we hold about you.</li>
          <li>Request correction of inaccurate data.</li>
          <li>Request deletion of your data (see Section 11).</li>
          <li>Withdraw consent at any time, where processing is based on consent, by emailing us. This does not affect processing done before you withdrew, or processing that rests on another legal basis.</li>
          <li>Object to or request restriction of certain processing.</li>
          <li>Have your grievance redressed (Section 17).</li>
          <li>Nominate another person to exercise your rights if you die or become unable to.</li>
          <li>Complain to the Data Protection Board of India if our response does not resolve the matter, or to your local data protection authority.</li>
        </ul>
        <p>
          Guests should direct these requests to the Property they stayed with, or to us at the
          contact below; we will coordinate with the Property where it is the Data Fiduciary for
          that data.
        </p>
      </>
    ),
  },
  {
    id: 'account-deletion',
    title: 'Account & data deletion',
    body: (
      <>
        <p>You can request deletion of a staff account and its personal data at any time:</p>
        <ol>
          <li>Email <strong>{SUPPORT_EMAIL}</strong> from the phone or email registered on the account, with the subject &ldquo;Account deletion request&rdquo;.</li>
          <li>Include your registered phone number or email so we can find your account.</li>
          <li>
            We verify the request and delete the account and personal data within 30 days, except
            data we must keep to meet legal, tax or regulatory obligations (for example billing
            records required by tax law, or guest-register data). That data is kept only as long
            as legally required and then deleted.
          </li>
        </ol>
        <p>
          Guests wishing to have their data deleted should contact the Property they stayed with,
          or email us and we will forward the request to the Property.
        </p>
        <Link to="/delete-account" className="pv-button">Request account deletion</Link>
      </>
    ),
  },
  {
    id: 'permissions',
    title: 'App permissions',
    body: (
      <>
        <p>The Android, iOS and Windows apps request these permissions, used only as described:</p>
        <div className="pv-table-wrap">
          <table className="pv-table">
            <caption>Device permissions and why we ask for them</caption>
            <thead>
              <tr><th scope="col">Permission</th><th scope="col">Used for</th></tr>
            </thead>
            <tbody>
              <tr><th scope="row">Camera</th><td>Photographing guest ID documents, assets or menu items during data entry</td></tr>
              <tr><th scope="row">Location</th><td>Letting staff pinpoint the Property&rsquo;s own address on a map during onboarding. Never used to track guests or staff, and never in the background</td></tr>
              <tr><th scope="row">Bluetooth and nearby devices</th><td>Finding and printing bills and receipts on a Bluetooth thermal printer. Not used to determine location</td></tr>
              <tr><th scope="row">USB</th><td>Printing to a USB receipt printer</td></tr>
              <tr><th scope="row">Files and downloads</th><td>Saving or opening bills, receipts and reports you download</td></tr>
              <tr><th scope="row">Notifications</th><td>Alerting staff to new bookings, orders and housekeeping tasks. Optional; can be turned off in device settings</td></tr>
              <tr><th scope="row">Internet</th><td>Syncing data with our servers</td></tr>
            </tbody>
          </table>
        </div>
        <p>
          Each permission is requested only when you use the matching feature, and can be reviewed
          or revoked at any time in your device&rsquo;s settings.
        </p>
      </>
    ),
  },
  {
    id: 'children',
    title: 'Children’s privacy',
    body: (
      <p>
        The Service is intended for adult hospitality staff and is not directed at children
        under 18. We do not knowingly collect personal data from children as account holders, or
        market to them. If we learn we have created an account for someone under 18, we will
        deactivate it and delete the data promptly; if you believe this has happened, email{' '}
        {SUPPORT_EMAIL}. A child&rsquo;s status as an occupant may be recorded solely as part of
        a guest booking&rsquo;s headcount (for pricing and occupancy), by the accompanying adult.
        Where a Property records a child as a guest, it must have the consent of the
        child&rsquo;s parent or lawful guardian. We do not track, monitor the behaviour of, or
        show targeted advertising to children.
      </p>
    ),
  },
  {
    id: 'international',
    title: 'International data transfer',
    body: (
      <p>
        Data is primarily stored and processed on servers located in India. If we or our service
        providers process data outside your country, such as the ID scan described in Section 7,
        we take steps to ensure it receives an equivalent level of protection as described in this
        policy.
      </p>
    ),
  },
  {
    id: 'dnt',
    title: 'Do-Not-Track',
    body: (
      <p>
        Some browsers and devices offer a Do-Not-Track setting. No uniform standard for
        recognising these signals has been finalised, so we do not currently respond to them.
        Because the Service uses no advertising or analytics trackers, it does not follow your
        browsing across other sites. If a standard we must follow is adopted, we will describe it
        in a revised policy.
      </p>
    ),
  },
  {
    id: 'changes',
    title: 'Changes to this policy',
    body: (
      <p>
        We may update this policy from time to time. Material changes will be reflected by
        updating the &ldquo;Effective date&rdquo; above, and, where required by law, we will
        provide additional notice.
      </p>
    ),
  },
  {
    id: 'contact',
    title: 'Contact & grievances',
    body: (
      <>
        <p>
          {COMPANY}, Vengurla, Maharashtra, India. For privacy questions, data requests or account
          deletion, email{' '}
          <a href={`mailto:${SUPPORT_EMAIL}`}><strong>{SUPPORT_EMAIL}</strong></a>. We consider and
          act on every request in line with applicable data protection law, and reply within{' '}
          {RESPONSE_DAYS} days.
        </p>
        <h3>Grievance Officer</h3>
        <p>
          Grievance Officer, {COMPANY}, Vengurla, Maharashtra, India. Email:{' '}
          <a href={`mailto:${SUPPORT_EMAIL}?subject=Privacy%20grievance`}>{SUPPORT_EMAIL}</a>{' '}
          (subject &ldquo;Privacy grievance&rdquo;). We acknowledge a grievance promptly and
          resolve it within {RESPONSE_DAYS} days. If you are not satisfied, you may complain to
          the Data Protection Board of India.
        </p>
        <p>A Marathi version of this policy is available on request at the address above.</p>
      </>
    ),
  },
];

function Toc({ active, onPick }) {
  return (
    <ol className="pv-toc__list">
      {SECTIONS.map((s, i) => (
        <li key={s.id}>
          <a
            href={`#${s.id}`}
            onClick={onPick}
            className={active === s.id ? 'is-active' : undefined}
            aria-current={active === s.id ? 'location' : undefined}
          >
            <span className="pv-toc__n">{String(i + 1).padStart(2, '0')}</span>
            {s.title}
          </a>
        </li>
      ))}
    </ol>
  );
}

export default function PrivacyPolicy() {
  const [active, setActive] = useState(SECTIONS[0].id);

  useEffect(() => {
    document.title = 'Privacy Policy · Checkin Karo';
    // Highlights the section nearest the top of the viewport in the contents list.
    const io = new IntersectionObserver(
      (entries) => {
        const hit = entries.filter((e) => e.isIntersecting).sort((a, b) => a.boundingClientRect.top - b.boundingClientRect.top)[0];
        if (hit) setActive(hit.target.id);
      },
      { rootMargin: '-80px 0px -65% 0px' }
    );
    SECTIONS.forEach((s) => {
      const el = document.getElementById(s.id);
      if (el) io.observe(el);
    });
    // The last section is too short to reach the observer's band, so pin it at the page end.
    const atEnd = () => {
      if (window.innerHeight + window.scrollY >= document.documentElement.scrollHeight - 4) {
        setActive(SECTIONS[SECTIONS.length - 1].id);
      }
    };
    window.addEventListener('scroll', atEnd, { passive: true });
    return () => {
      io.disconnect();
      window.removeEventListener('scroll', atEnd);
    };
  }, []);

  return (
    <div className="pv">
      <a href="#pv-main" className="pv-skip">Skip to content</a>

      <header className="pv-top">
        <div className="pv-top__in">
          <Link to="/login" className="pv-brand" aria-label="Checkin Karo home">
            <img src="/logo.png" alt="" width="36" height="36" />
            <span>Checkin Karo</span>
          </Link>
          <nav className="pv-top__nav" aria-label="Page actions">
            {/* Plain anchor: "/" is the landing page served by the backend, not an SPA route. */}
            <a href="/" className="pv-ghost">
              <Icon name="back" size={16} /> <span>Back</span>
            </a>
          </nav>
        </div>
      </header>

      <section className="pv-hero">
        <div className="pv-hero__in">
          <div className="pv-hero__logo">
            <img src="/logo.png" alt="Checkin Karo logo" width="84" height="84" />
          </div>
          <p className="pv-eyebrow">Legal</p>
          <h1>Privacy Policy</h1>
          <p className="pv-lede">
            How {COMPANY} collects, uses and protects information in the Checkin Karo hotel and
            lodge management platform.
          </p>
          <dl className="pv-meta">
            <div><dt>Effective</dt><dd>{EFFECTIVE_DATE}</dd></div>
            <div><dt>Version</dt><dd>{VERSION}</dd></div>
            <div><dt>Applies to</dt><dd>Web · Android · iOS · Windows</dd></div>
          </dl>
        </div>
      </section>

      <div className="pv-layout">
        <aside className="pv-toc" aria-label="Contents">
          <p className="pv-toc__title"><Icon name="list" size={16} /> Contents</p>
          <Toc active={active} />
        </aside>

        <details className="pv-toc-m">
          <summary><Icon name="list" size={16} /> Contents</summary>
          <Toc
            active={active}
            onPick={(e) => e.currentTarget.closest('details').removeAttribute('open')}
          />
        </details>

        <main id="pv-main" className="pv-doc">
          {SECTIONS.map((s, i) => (
            <section key={s.id} id={s.id} className="pv-sec" aria-labelledby={`${s.id}-h`}>
              <header className="pv-sec__head">
                <span className="pv-sec__n" aria-hidden="true">{String(i + 1).padStart(2, '0')}</span>
                <h2 id={`${s.id}-h`}>{s.title}</h2>
              </header>
              <div className="pv-sec__body">{s.body}</div>
            </section>
          ))}
        </main>
      </div>

      <footer className="pv-foot">
        <div className="pv-foot__in">
          <div className="pv-foot__brand">
            <img src="/logo.png" alt="" width="44" height="44" />
            <div>
              <strong>Checkin Karo</strong>
              <span>by {COMPANY}</span>
            </div>
          </div>
          <div className="pv-foot__ask">
            <p>Questions about your data?</p>
            <a href={`mailto:${SUPPORT_EMAIL}`} className="pv-button pv-button--amber">
              <Icon name="mail" size={16} /> {SUPPORT_EMAIL}
            </a>
          </div>
        </div>
        <p className="pv-foot__fine">
          &copy; {new Date().getFullYear()} {COMPANY}. All rights reserved. &middot;{' '}
          <Link to="/help">Help center</Link> &middot;{' '}
          <Link to="/delete-account">Delete my account</Link>
        </p>
      </footer>
    </div>
  );
}
