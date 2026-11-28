import { useRef, useState } from 'react'
import { motion, AnimatePresence, useScroll, useSpring, useTransform, LayoutGroup } from 'framer-motion'
import {
  Clock, Snowflake, Compass, CalendarRange, FileText, Percent, BookUser, ArrowRight, Plus, Phone,
  CalendarCheck2, ReceiptIndianRupee, QrCode, PartyPopper, BarChart3, MessageCircle, MonitorSmartphone,
  KeyRound, ChefHat, ShieldCheck, WifiOff, UsersRound, Calculator, Inbox, SprayCan, Tag, Banknote, Waves, Sparkles, CheckCircle2,
} from 'lucide-react'

export const ease = [0.22, 1, 0.36, 1]
// Where "Login" goes. Production: the web app shares this origin, so '/login'.
// Dev: the frontend's own Vite server (5173) — override with VITE_LOGIN_URL if yours differs.
export const LOGIN_URL = import.meta.env.VITE_LOGIN_URL
  || (import.meta.env.DEV ? `http://${location.hostname}:5173/login` : '/login')
export const SUPPORT_EMAIL = 'support@vengurlatech.com'
export const PHONES = [['+91 94222 29951', '+919422229951'], ['+91 70307 29951', '+917030729951']]

/* Scroll-triggered reveal; `i` staggers siblings. */
const reveal = (i = 0) => ({
  initial: { opacity: 0, y: 28 }, whileInView: { opacity: 1, y: 0 },
  viewport: { once: true, margin: '-80px' }, transition: { duration: .7, delay: i * .08, ease },
})

function Head({ eyebrow, title, sub, dark }) {
  return (
    <motion.div {...reveal()} className="mx-auto max-w-2xl text-center">
      <p className={`text-xs font-semibold uppercase tracking-[.2em] ${dark ? 'text-gold-soft' : 'text-crimson'}`}>{eyebrow}</p>
      <h2 className={`font-display mt-3 text-3xl font-semibold leading-tight sm:text-5xl ${dark ? 'text-white' : 'text-ink'}`}>{title}</h2>
      {sub && <p className={`mt-4 text-lg leading-relaxed ${dark ? 'text-white/65' : 'text-slate-body'}`}>{sub}</p>}
    </motion.div>
  )
}

/* ───────────── Ticker ───────────── */
const TICK = ['Visual tape chart', 'Flexible check-in cycles', 'GST or non-GST bills', 'Smart room pricing', 'QR food ordering', 'WhatsApp alerts', 'Housekeeping & laundry', 'Events & functions', 'Business reports']
export function Ticker() {
  const row = [...TICK, ...TICK]
  return (
    <div className="overflow-hidden border-y border-black/5 bg-white py-4" aria-label="Highlights">
      <div className="marquee flex w-max gap-10 whitespace-nowrap">
        {row.map((t, i) => (
          <span key={i} className="flex items-center gap-10 text-sm font-medium text-navy">
            {t}<span className="h-1.5 w-1.5 rounded-full bg-crimson" aria-hidden />
          </span>
        ))}
      </div>
    </div>
  )
}

/* ───────────── Story: why generic hotel software fails ───────────── */
const REALITY = [
  [Clock, 'Your check-in cycle', 'Bill by 24 hours from arrival, by the night, or by fixed check-in and checkout times — set per hotel.'],
  [Snowflake, 'AC as an extra', 'Charge AC per night on top of the room rate, so one room can serve fan and AC guests.'],
  [Compass, 'Rates from room features', 'Price what a room has — like sea facing — and the rate follows.'],
  [CalendarRange, 'Rates follow the calendar', 'Add seasons with their own date range and percentage adjustment.'],
  [FileText, 'GST or non-GST bills', 'Pick the billing mode that suits your hotel and print bills instantly.'],
  [Percent, 'Discounts at the desk', 'Record the concession when you book or bill. GST is worked out on the discounted amount.'],
  [BookUser, 'The register, done at check-in', 'Occupants, ID proofs, vehicle numbers and Form C for foreign guests — captured once.'],
]
export function Story() {
  return (
    <section id="why" className="bg-white px-5 py-24 sm:py-32">
      <div className="mx-auto grid max-w-6xl gap-12 lg:grid-cols-[.9fr_1.1fr]">
        <div className="lg:sticky lg:top-32 lg:self-start">
          <motion.p {...reveal()} className="text-xs font-semibold uppercase tracking-[.2em] text-crimson">Why Checkin Karo</motion.p>
          <motion.h2 {...reveal(1)} className="font-display mt-3 text-4xl font-semibold leading-[1.08] sm:text-5xl">
            Built around how <em className="text-navy not-italic underline decoration-gold decoration-4 underline-offset-8">your</em> hotel runs.
          </motion.h2>
          <motion.p {...reveal(2)} className="mt-6 max-w-md text-lg leading-relaxed text-slate-body">
            No two hotels bill alike. Check-in cycles, room rates, seasons and tax treatment differ from one property to the next, so Checkin Karo is set up around yours.
          </motion.p>
        </div>
        <ul className="grid gap-4 sm:grid-cols-2">
          {REALITY.map(([Icon, t, d], i) => (
            <motion.li
              key={t} {...reveal(i % 2)} whileHover={{ y: -4 }}
              className={`rounded-2xl bg-white p-6 shadow-[0_1px_2px_rgba(7,30,58,.05),0_14px_32px_-14px_rgba(7,30,58,.2)] ring-1 ring-black/5 ${i === 6 ? 'sm:col-span-2' : ''}`}
            >
              <span className="grid h-11 w-11 place-items-center rounded-xl bg-crimson text-white"><Icon size={20} aria-hidden /></span>
              <h3 className="mt-4 text-lg font-semibold">{t}</h3>
              <p className="mt-1.5 leading-relaxed text-slate-body">{d}</p>
            </motion.li>
          ))}
        </ul>
      </div>
    </section>
  )
}

/* ───────────── Why owners switch: outcomes, each backed by a shipped feature ───────────── */
const REASONS = [
  [ShieldCheck, 'Bookings without clashes', 'The system stops the same room being booked twice for one night. If two offline devices sell the same room, it is caught when they sync.'],
  [WifiOff, 'The desk never stops', 'The app keeps taking bookings, check-ins, check-outs and bills with no internet, then syncs in order when the network returns.'],
  [UsersRound, 'Staff see only what they need', 'Roles for owner, reception, kitchen, captain, accountant, housekeeping and laundry — plus custom roles with their own permissions.'],
  [Calculator, 'Bills right the first time', 'Stay length under your check-in cycle, AC, season and GST are worked out for you — GST or non-GST, ready to print or share.'],
  [MessageCircle, 'Guests kept in the loop', 'WhatsApp messages go out automatically: booking confirmation, check-in welcome, stay reminders and bills.'],
  [Inbox, "Enquiries don't slip away", 'Guests see your room types, rates and free rooms on a public page, then enquire or message you on WhatsApp. Follow up from one inbox.'],
]
export function Reasons() {
  return (
    <section className="grain relative overflow-hidden bg-ink px-5 py-24 text-white sm:py-32">
      <div className="absolute -left-32 top-10 h-96 w-96 rounded-full bg-royal/40 blur-[120px]" aria-hidden />
      <Head dark eyebrow="Why owners switch" title="Fewer clashes. Faster check-ins. Guests kept informed." sub="Everything here is something Checkin Karo does today." />
      <ul className="relative mx-auto mt-14 grid max-w-6xl gap-4 sm:grid-cols-2 lg:grid-cols-3">
        {REASONS.map(([Icon, t, d], i) => (
          <motion.li
            key={t} {...reveal(i % 3)} whileHover={{ y: -5 }}
            className="rounded-3xl bg-white/[.05] p-7 ring-1 ring-white/10 transition-colors hover:bg-white/[.08] hover:ring-gold/40"
          >
            <span className="grid h-11 w-11 place-items-center rounded-xl bg-crimson text-white"><Icon size={20} aria-hidden /></span>
            <h3 className="font-display mt-5 text-2xl font-semibold">{t}</h3>
            <p className="mt-2 leading-relaxed text-white/65">{d}</p>
          </motion.li>
        ))}
      </ul>
      <motion.div {...reveal()} className="relative mt-12 text-center">
        <a href={`tel:${PHONES[0][1]}`} className="group inline-flex min-h-12 items-center gap-2 font-semibold text-gold-soft hover:text-gold">
          Call us for a free demo <ArrowRight size={18} className="transition-transform group-hover:translate-x-1" aria-hidden />
        </a>
      </motion.div>
    </section>
  )
}

/* ───────────── Features bento ───────────── */
const FEATS = [
  [CalendarCheck2, 'Visual tape chart', 'See every room and date on one calendar. Book or move rooms in a tap — vacant, reserved, checked in and checked out at a glance.', 'lg:col-span-2'],
  [ReceiptIndianRupee, 'GST or non-GST bills', 'Advances, receipts and bills, ready to print or share.', ''],
  [QrCode, 'QR food ordering', 'Guests scan a QR in the room or at the table and order from their phone. The kitchen sees one queue.', ''],
  [SprayCan, 'Housekeeping & laundry', 'Track room cleaning and laundry in one place.', ''],
  [PartyPopper, 'Events & functions', 'Quote, book and bill weddings, parties and functions.', ''],
  [Tag, 'Smart room pricing', 'Different rates by season and by room type — AC, sea view and more.', 'lg:col-span-2'],
  [MessageCircle, 'WhatsApp alerts', 'Automatic messages for booking, check-in, stay reminders and bills.', ''],
  [BarChart3, 'Reports & back office', 'Occupancy, revenue, collections, GST and profit & loss — plus expenses, staff payroll and credit accounts.', ''],
  [MonitorSmartphone, 'On every device', 'Android app, Windows desktop and web browser, one login everywhere.', 'lg:col-span-2'],
]
export function Features() {
  return (
    <section id="features" className="bg-mist/60 px-5 py-24 sm:py-32">
      <Head eyebrow="Features" title="Everything your front desk needs." sub="No registers, no Excel sheets, no confusion at checkout." />
      <div className="mx-auto mt-14 grid max-w-6xl gap-4 sm:grid-cols-2 lg:grid-cols-4">
        {FEATS.map(([Icon, t, d, span], i) => (
          <motion.article
            key={t} {...reveal(i % 4)} whileHover={{ y: -5 }}
            className={`group relative overflow-hidden rounded-3xl bg-white p-7 ring-1 ring-black/5 shadow-[0_14px_32px_-18px_rgba(7,30,58,.3)] ${span}`}
          >
            <div className="absolute -right-10 -top-10 h-32 w-32 rounded-full bg-gold/0 blur-2xl transition-colors duration-500 group-hover:bg-crimson/20" aria-hidden />
            <span className="relative grid h-12 w-12 place-items-center rounded-2xl bg-crimson text-white shadow-lg shadow-crimson/30"><Icon size={22} aria-hidden /></span>
            <h3 className="relative mt-5 text-xl font-semibold">{t}</h3>
            <p className="relative mt-2 leading-relaxed text-slate-body">{d}</p>
          </motion.article>
        ))}
      </div>
    </section>
  )
}

/* ───────────── Roles: tabs with a shared-layout pill ───────────── */
const ROLES = {
  Owner: [Banknote, 'Sees the money.', 'Rooms and rates, staff roles, collections and reports — in one place.', ['Rate chart & seasons', 'Occupancy, GST & profit reports', 'Staff roles & permissions']],
  Reception: [KeyRound, 'Fast check-in, fast check-out.', 'Repeat guests are recognised automatically, so your front desk moves faster.', ['Visual tape chart', 'Guest register with ID & vehicles', 'Bills in seconds']],
  Kitchen: [ChefHat, 'One queue. Nothing else.', 'Room and table food orders arrive in a single kitchen queue.', ['Live order queue', 'Room & table orders', 'Added to the room bill']],
  Guest: [Waves, 'No app to install.', 'Scan a QR to order food from your phone and follow the order. After checkout, a WhatsApp link opens a short feedback form.', ['Room & table QR', 'Order status on phone', 'Feedback after checkout']],
}
export function Roles() {
  const [tab, setTab] = useState('Owner')
  const [Icon, title, body, pts] = ROLES[tab]
  return (
    <section className="bg-white px-5 py-24 sm:py-32">
      <Head eyebrow="One system, four people" title="Everyone sees exactly what they need." />
      <div className="mx-auto mt-12 max-w-5xl">
        <LayoutGroup>
          <div role="tablist" aria-label="Roles" className="mx-auto flex w-fit max-w-full overflow-x-auto rounded-2xl bg-white p-1.5 ring-1 ring-black/5">
            {Object.keys(ROLES).map((r) => (
              <button
                key={r} role="tab" aria-selected={tab === r} onClick={() => setTab(r)}
                className={`relative min-h-11 rounded-xl px-5 text-sm font-semibold transition-colors ${tab === r ? 'text-white' : 'text-slate-body hover:text-ink'}`}
              >
                {tab === r && <motion.span layoutId="role-pill" transition={{ type: 'spring', stiffness: 380, damping: 32 }} className="absolute inset-0 rounded-xl bg-navy" />}
                <span className="relative">{r}</span>
              </button>
            ))}
          </div>
        </LayoutGroup>

        <div className="mt-8 min-h-[18rem]">
          <AnimatePresence mode="wait">
            <motion.div
              key={tab} role="tabpanel"
              initial={{ opacity: 0, y: 18 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -10 }} transition={{ duration: .35, ease }}
              className="grid gap-8 overflow-hidden rounded-3xl bg-ink p-8 text-white sm:p-12 md:grid-cols-[1.2fr_1fr]"
            >
              <div>
                <span className="grid h-12 w-12 place-items-center rounded-2xl bg-crimson text-white"><Icon size={22} aria-hidden /></span>
                <h3 className="font-display mt-5 text-3xl font-semibold sm:text-4xl">{title}</h3>
                <p className="mt-4 max-w-md text-lg leading-relaxed text-white/70">{body}</p>
              </div>
              <ul className="space-y-3 self-center">
                {pts.map((p, i) => (
                  <motion.li key={p} initial={{ opacity: 0, x: 20 }} animate={{ opacity: 1, x: 0 }} transition={{ delay: .15 + i * .08, ease }}
                    className="flex items-center gap-3 rounded-xl bg-white/6 px-4 py-3.5 ring-1 ring-white/10">
                    <CheckCircle2 size={18} className="shrink-0 text-gold" aria-hidden />{p}
                  </motion.li>
                ))}
              </ul>
            </motion.div>
          </AnimatePresence>
        </div>
      </div>
    </section>
  )
}

/* ───────────── Interactive front-desk board ───────────── */
const RATE = 1200
const STATES = [
  ['vacant', 'Vacant', 'bg-emerald-400/15 text-emerald-200 ring-emerald-300/30'],
  ['occupied', 'Occupied', 'bg-gold/20 text-gold-soft ring-gold/40'],
  ['cleaning', 'Cleaning', 'bg-sky-400/15 text-sky-200 ring-sky-300/30'],
]
const ROOMS = ['101', '102', '103', '104', '201', '202', '203', '204', '301', '302', '303', '304']

export function RateDemo() {
  const [st, setSt] = useState(() => ROOMS.map((_, i) => (i % 3 === 1 ? 1 : i === 5 ? 2 : 0)))
  const next = (i) => setSt(st.map((s, j) => (j === i ? (s + 1) % 3 : s)))
  const count = (n) => st.filter((s) => s === n).length
  const occ = count(1)
  const revenue = occ * RATE
  const spring = useSpring(revenue, { stiffness: 120, damping: 20 })
  spring.set(revenue)
  const shown = useTransform(spring, (v) => '₹' + Math.round(v).toLocaleString('en-IN'))

  return (
    <section id="demo" className="relative overflow-hidden bg-navy px-5 py-24 text-white sm:py-32">
      <div className="absolute -right-40 top-0 h-96 w-96 rounded-full bg-royal/50 blur-[120px]" aria-hidden />
      <Head dark eyebrow="Try the front desk" title="Tap a room. See the day change." sub="Check guests in, send rooms to housekeeping, free them again. Occupancy and revenue follow instantly." />
      <div className="relative mx-auto mt-14 grid max-w-4xl gap-6 md:grid-cols-[1.4fr_1fr]">
        <motion.div {...reveal()} className="grid grid-cols-3 gap-3 sm:grid-cols-4">
          {ROOMS.map((r, i) => {
            const [, label, cls] = STATES[st[i]]
            return (
              <motion.button
                key={r} whileTap={{ scale: .95 }} onClick={() => next(i)}
                aria-label={`Room ${r}, ${label}. Tap to change.`}
                className={`min-h-20 rounded-2xl px-3 py-3 text-left ring-1 transition-colors ${cls}`}
              >
                <b className="font-display block text-2xl font-semibold">{r}</b>
                <span className="text-xs font-medium uppercase tracking-wider">{label}</span>
              </motion.button>
            )
          })}
        </motion.div>

        <motion.div {...reveal(1)} className="rounded-3xl bg-paper p-7 text-ink shadow-2xl shadow-black/30">
          <p className="text-xs font-semibold uppercase tracking-widest text-slate-body">Today's room revenue</p>
          <motion.p className="font-display mt-3 text-6xl font-semibold text-navy">{shown}</motion.p>
          <dl className="mt-6 space-y-2 border-t border-black/10 pt-5 text-sm">
            <div className="flex justify-between"><dt className="text-slate-body">Occupancy</dt><dd>{Math.round((occ / ROOMS.length) * 100)}%</dd></div>
            {STATES.map(([k, label], n) => (
              <div key={k} className="flex justify-between"><dt className="text-slate-body">{label}</dt><dd>{count(n)} rooms</dd></div>
            ))}
          </dl>
          <p className="mt-5 text-xs text-slate-body">Illustrative at ₹{RATE.toLocaleString('en-IN')} a night. Every hotel sets its own rates.</p>
        </motion.div>
      </div>
    </section>
  )
}

/* ───────────── How it works: line draws with scroll ───────────── */
const STEPS = [
  ['Call us for a free demo', 'See it working for your hotel.'],
  ['Add rooms and rates', 'Set up your rooms and prices.'],
  ['Start checking in', 'Bookings, bills and reports from day one.'],
]
export function Steps() {
  const ref = useRef(null)
  const { scrollYProgress } = useScroll({ target: ref, offset: ['start 75%', 'end 60%'] })
  const h = useSpring(useTransform(scrollYProgress, [0, 1], ['0%', '100%']), { stiffness: 100, damping: 30 })
  return (
    <section id="how" className="bg-white px-5 py-24 sm:py-32">
      <Head eyebrow="How it works" title="Start in three steps." sub="From first call to first check-in." />
      <div ref={ref} className="relative mx-auto mt-16 max-w-2xl">
        <div className="absolute bottom-6 left-6 top-6 w-px bg-black/10" aria-hidden />
        <motion.div style={{ height: h }} className="absolute left-6 top-6 w-px bg-gradient-to-b from-crimson to-royal" aria-hidden />
        {STEPS.map(([t, d], i) => (
          <motion.div key={t} {...reveal()} className="relative flex gap-6 pb-14 last:pb-0">
            <span className="z-10 grid h-12 w-12 shrink-0 place-items-center rounded-full bg-crimson font-display text-lg font-semibold text-white ring-8 ring-white">{i + 1}</span>
            <div className="pt-1.5"><h3 className="text-xl font-semibold">{t}</h3><p className="mt-1.5 leading-relaxed text-slate-body">{d}</p></div>
          </motion.div>
        ))}
      </div>
    </section>
  )
}

/* ───────────── FAQ ───────────── */
const FAQS = [
  ['How do I get started?', 'Call +91 94222 29951 or +91 70307 29951 for a free demo, then add your rooms and rates and start checking in.'],
  ['Do guests need an app?', 'No. Guests scan a QR code to order food from their phone, and after checkout a WhatsApp link opens a short feedback form.'],
  ['Does it take online bookings or payments?', 'No. Guests can enquire from your public page or on WhatsApp, and your team confirms and enters the booking. There is no online payment gateway.'],
  ['Is GST billing supported?', 'Yes. Pick the billing mode that suits your hotel — GST or non-GST — and print bills instantly.'],
  ['Can the desk work without internet?', 'Yes. The app keeps taking bookings, check-ins, check-outs and bills offline, and syncs when the connection returns.'],
  ['Does it send WhatsApp messages to guests?', 'Yes. Booking confirmations, check-in welcomes, stay reminders and bills are sent automatically.'],
  ['Which devices does it run on?', 'An Android app, a Windows desktop app, and the web version in any browser.'],
]
export function Faq() {
  const [open, setOpen] = useState(0)
  return (
    <section id="faq" className="bg-mist/60 px-5 py-24 sm:py-32">
      <Head eyebrow="Questions" title="Good to know." />
      <div className="mx-auto mt-12 max-w-3xl space-y-3">
        {FAQS.map(([q, a], i) => {
          const on = open === i
          return (
            <motion.div key={q} {...reveal(0)} className="overflow-hidden rounded-2xl bg-white ring-1 ring-black/5">
              <button onClick={() => setOpen(on ? -1 : i)} aria-expanded={on} className="flex min-h-16 w-full items-center justify-between gap-4 px-6 text-left font-semibold">
                {q}
                <motion.span animate={{ rotate: on ? 45 : 0 }} className="grid h-8 w-8 shrink-0 place-items-center rounded-full bg-mist text-navy"><Plus size={18} aria-hidden /></motion.span>
              </button>
              <AnimatePresence initial={false}>
                {on && (
                  <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: 'auto', opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: .3, ease }}>
                    <p className="px-6 pb-6 leading-relaxed text-slate-body">{a}</p>
                  </motion.div>
                )}
              </AnimatePresence>
            </motion.div>
          )
        })}
      </div>
    </section>
  )
}

/* ───────────── Final CTA ───────────── */
export function Cta() {
  return (
    <section className="bg-white px-5 py-24 sm:py-28">
      <motion.div
        {...reveal()}
        className="grain relative mx-auto max-w-5xl overflow-hidden rounded-[2rem] bg-ink px-6 py-16 text-center text-white sm:px-16 sm:py-20"
      >
        <div className="absolute -left-20 -top-20 h-72 w-72 rounded-full bg-royal/50 blur-[90px]" aria-hidden />
        <div className="absolute -bottom-24 -right-16 h-72 w-72 rounded-full bg-crimson/30 blur-[100px]" aria-hidden />
        <h2 className="font-display relative text-4xl font-semibold leading-tight sm:text-5xl">Call us for a free demo.</h2>
        <p className="relative mx-auto mt-4 max-w-xl text-lg text-white/70">See it working for your hotel. A product of Vengurla Tech Private Limited.</p>
        <div className="relative mt-9 flex flex-wrap justify-center gap-3">
          <motion.a href={`tel:${PHONES[0][1]}`} whileHover={{ scale: 1.05 }} whileTap={{ scale: .95 }} className="btn-crimson inline-flex min-h-12 items-center gap-2 rounded-xl px-7">
            <Phone size={18} aria-hidden /> {PHONES[0][0]}
          </motion.a>
          <motion.a href={`tel:${PHONES[1][1]}`} whileHover={{ scale: 1.03 }} whileTap={{ scale: .97 }} className="inline-flex min-h-12 items-center gap-2 rounded-xl px-7 font-medium ring-1 ring-white/25 hover:bg-white/8">
            <Phone size={18} aria-hidden /> {PHONES[1][0]}
          </motion.a>
        </div>
        <p className="relative mt-6 text-sm text-white/60">
          <a href={`mailto:${SUPPORT_EMAIL}`} className="underline underline-offset-4 hover:text-white">{SUPPORT_EMAIL}</a> · Existing customer? <a href={LOGIN_URL} className="underline underline-offset-4 hover:text-white">Login</a>
        </p>
      </motion.div>
    </section>
  )
}
