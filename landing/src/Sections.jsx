import { useRef, useState } from 'react'
import { motion, AnimatePresence, useScroll, useSpring, LayoutGroup } from 'framer-motion'
import {
  Check, Plus, Phone, ChevronRight, MessageCircle, WifiOff, QrCode, PartyPopper, BarChart3, MonitorSmartphone, Globe, Wine, IdCard, Car, FileText, Clock, KeyRound, UtensilsCrossed, SprayCan, CalendarDays, ReceiptIndianRupee,
} from 'lucide-react'

// Where "Login" goes. Production: the web app shares this origin, so '/login'.
// Dev: the frontend's own Vite server (5173); override with VITE_LOGIN_URL if yours differs.
export const LOGIN_URL = import.meta.env.VITE_LOGIN_URL
  || (import.meta.env.DEV ? `http://${location.hostname}:5173/login` : '/login')
export const SUPPORT_EMAIL = 'support@vengurlatech.com'
export const PHONES = [['+91 94222 29951', '+919422229951'], ['+91 70307 29951', '+917030729951']]
export const WHATSAPP_URL = `https://wa.me/${PHONES[0][1].slice(1)}?text=${encodeURIComponent('Hello, I would like a demo of Checkin Karo for my hotel.')}`

const H2 = 'text-4xl font-extrabold leading-[1.05] sm:text-6xl'

// One entrance for the whole page: rise and fade, once. Transforms are dropped for reduced motion (MotionConfig).
const EASE = [0.22, 1, 0.36, 1]
function Reveal({ as = 'div', delay = 0, ...props }) {
  const Tag = motion[as]
  return <Tag initial={{ opacity: 0, y: 28 }} whileInView={{ opacity: 1, y: 0 }} viewport={{ once: true, margin: '0px 0px -60px' }}
    transition={{ duration: .7, delay, ease: EASE }} {...props} />
}

/* ───────────── Highlights: the reasons to pick us ───────────── */
function ScanArt() {
  return (
    <div className="w-full max-w-52">
      <div className="relative overflow-hidden rounded-lg bg-white p-3">
        <div className="flex gap-2.5">
          <span className="h-10 w-9 shrink-0 rounded bg-slate-200" />
          <span className="flex-1 space-y-1.5 pt-1"><i className="block h-2 w-full rounded bg-slate-200" /><i className="block h-2 w-2/3 rounded bg-slate-200" /><i className="block h-2 w-4/5 rounded bg-slate-200" /></span>
        </div>
        <motion.span className="absolute inset-x-0 top-0 h-0.5 bg-red shadow-[0_0_14px_3px_rgba(214,17,50,.55)]"
          animate={{ y: [4, 60, 4] }} transition={{ duration: 2.6, repeat: Infinity, ease: 'easeInOut' }} />
      </div>
      {[['Name', 'Meera Kamat'], ['ID', 'Driving licence']].map(([k, v]) => (
        <p key={k} className="mt-1.5 flex justify-between rounded bg-white/10 px-2.5 py-1 text-xs"><span className="text-white/70">{k}</span><b>{v}</b></p>
      ))}
    </div>
  )
}

function ChannelArt() {
  return (
    <div className="flex w-full max-w-56 items-center text-xs font-semibold">
      <span className="rounded-lg bg-red px-3 py-3 text-center leading-tight">Your<br />rooms</span>
      <span className="relative mx-1 h-0.5 flex-1 bg-white/25">
        <motion.i className="absolute -top-[3px] h-2 w-2 rounded-full bg-gold" animate={{ left: ['0%', '100%', '0%'] }} transition={{ duration: 3, repeat: Infinity, ease: 'linear' }} />
      </span>
      <span className="space-y-1.5">
        {['Booking site 1', 'Booking site 2', 'Booking site 3'].map((n) => <span key={n} className="block rounded-md bg-white px-2.5 py-1.5 text-ink">{n}</span>)}
      </span>
    </div>
  )
}

function PageArt() {
  return (
    <div className="w-full max-w-52 overflow-hidden rounded-lg bg-white text-ink">
      <p className="truncate bg-slate-100 px-2.5 py-1.5 text-[10px] font-semibold text-muted">/hotel/your-hotel</p>
      <div className="flex items-end justify-between gap-2 p-3">
        <p className="font-display text-5xl font-extrabold leading-none text-red">0%</p>
        <p className="pb-1 text-right text-xs font-semibold leading-tight text-navy">commission</p>
      </div>
      <p className="mx-3 mb-3 rounded-md bg-navy py-1.5 text-center text-xs font-bold text-white">Send enquiry</p>
    </div>
  )
}

function ChatArt() {
  return (
    <div className="w-full max-w-52 space-y-1.5 text-xs font-medium text-ink">
      {['Booking confirmed', 'Welcome to your stay', 'Here is your bill'].map((t, i) => (
        <Reveal as="p" key={t} delay={.2 + i * .35} className="w-fit rounded-xl rounded-bl-sm bg-[#e3f7d9] px-3 py-2">{t} <Check size={12} className="inline text-[#2f7fe4]" aria-hidden /></Reveal>
      ))}
    </div>
  )
}

const HIGHLIGHTS = [
  [ScanArt, 'AI ID scan', 'Photograph the guest\'s ID and the name and number fill themselves in. Your staff check and save.'],
  [ChannelArt, 'OTA channel manager', 'Send rooms and prices to booking sites, and get their bookings on your desk.'],
  [PageArt, 'Your own booking page', 'Guests see rooms and rates and enquire with you directly. No commission.'],
  [ChatArt, 'Automatic WhatsApp', 'Confirmation, welcome, reminder and bill go to the guest without typing.'],
]
export function Highlights() {
  return (
    <section id="highlights" className="morning px-5 py-20 sm:py-24">
      <div className="mx-auto max-w-6xl">
        <Reveal className="text-center">
          <h2 className="text-3xl font-extrabold leading-[1.05] text-navy sm:text-5xl">What makes your desk faster</h2>
          <p className="mt-2 text-muted sm:text-lg">Less typing, more direct guests, every booking in one place.</p>
        </Reveal>
        <ul className="mt-8 grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
          {HIGHLIGHTS.map(([Art, t, d], i) => (
            <Reveal as="li" key={t} delay={i * .08}
              className="flex flex-col overflow-hidden rounded-2xl border border-slate-200 bg-white shadow-sm transition-[translate,box-shadow] duration-300 hover:-translate-y-2 hover:shadow-[0_28px_50px_-24px_rgba(10,58,107,.4)] motion-reduce:hover:translate-y-0">
              <div className="grid h-44 place-items-center bg-gradient-to-br from-navy to-[#061a34] px-4 text-white" aria-hidden><Art /></div>
              <div className="p-5">
                <h3 className="text-xl font-bold text-navy">{t}</h3>
                <p className="mt-2 text-sm leading-relaxed text-muted">{d}</p>
              </div>
            </Reveal>
          ))}
        </ul>
      </div>
    </section>
  )
}

/* ───────────── A day at the desk: a real sequence, so it gets a timeline ───────────── */
const DAY = [
  [MessageCircle, '9:10 am', 'An enquiry comes in',
    'Guests see your room types, rates and free rooms on a public page, then enquire or message you on WhatsApp. Bookings from online booking sites arrive through the channel manager.',
    'Enquiry', [['Guest', 'Meera Kamat'], ['Wants', 'AC room, 2 nights'], ['Via', 'WhatsApp']], 'Your team confirms and enters the booking'],
  [KeyRound, '12:00 pm', 'The guest checks in',
    'Occupants, ID proofs, vehicle numbers and Form C for foreign guests are captured once. Repeat guests are recognised.',
    'Check in, room 103', [['ID proof', 'Recorded'], ['Vehicle', 'MH 07, recorded'], ['Cycle', '24 hours']], 'Welcome message sent on WhatsApp'],
  [UtensilsCrossed, '1:30 pm', 'Lunch is ordered from the room',
    'The guest scans a QR code and orders from their phone. No app to install. The kitchen sees one queue.',
    'Kitchen queue', [['Fish thali', '× 2'], ['Sol kadhi', '× 2'], ['For', 'Room 103']], 'Added to the room bill'],
  [SprayCan, '4:00 pm', 'Rooms get turned around',
    'Room cleaning and laundry are tracked in one place, and each staff role sees only what it needs.',
    'Housekeeping', [['101', 'Clean'], ['102', 'In progress'], ['201', 'Waiting']], 'Front desk sees it at once'],
  [ReceiptIndianRupee, '11:00 am', 'Checkout, billed right',
    'Next morning. Stay length, AC, season, discount and GST are worked out for you. Print the bill or share it.',
    'Bill, room 103', [['Room, 2 nights', '₹4,000'], ['Food', '₹640'], ['Advance paid', '− ₹1,000']], 'Ready to print or share'],
]

function Screen({ i }) {
  const [Icon, , , , title, rows, note] = DAY[i]
  return (
    <div className="rounded-3xl bg-white p-6 text-ink shadow-[0_30px_60px_-20px_rgba(0,0,0,.55)] sm:p-8">
      <div className="flex items-center gap-3">
        <span className="grid h-12 w-12 place-items-center rounded-2xl bg-red text-white"><Icon size={22} aria-hidden /></span>
        <p className="font-display text-xl font-bold">{title}</p>
      </div>
      <dl className="mt-5">
        {rows.map(([k, v]) => (
          <div key={k} className="flex justify-between gap-4 border-b border-blush py-3">
            <dt className="text-muted">{k}</dt><dd className="text-right font-semibold">{v}</dd>
          </div>
        ))}
      </dl>
      <p className="mt-5 flex items-center gap-2 text-sm font-semibold text-navy"><Check size={16} aria-hidden />{note}</p>
    </div>
  )
}

export function Day() {
  const [at, setAt] = useState(0)
  const ref = useRef(null)
  const { scrollYProgress } = useScroll({ target: ref, offset: ['start center', 'end center'] })
  const line = useSpring(scrollYProgress, { stiffness: 120, damping: 30 })

  return (
    <section id="day" className="evening px-5 py-24 text-white sm:py-32">
      <div className="mx-auto max-w-6xl">
        <Reveal>
          <h2 className={`${H2} max-w-3xl`}>One day at your front desk</h2>
          <p className="mt-5 max-w-xl text-lg text-white/85">From the first enquiry to the final bill, everything stays in one place.</p>
        </Reveal>
        <div className="mt-14 grid gap-16 lg:grid-cols-2">
          <ol ref={ref} className="relative">
            <span className="absolute bottom-0 left-0 top-0 w-1 rounded bg-white/15" aria-hidden />
            <motion.span style={{ scaleY: line }} className="absolute bottom-0 left-0 top-0 w-1 origin-top rounded bg-gold" aria-hidden />
            {DAY.map(([, time, head, body], i) => (
              <motion.li
                key={head} onViewportEnter={() => setAt(i)} viewport={{ margin: '-45% 0px -45% 0px' }}
                className="flex flex-col justify-center py-10 pl-8 lg:min-h-[55vh]"
              >
                <p className="font-display text-2xl font-bold text-gold">{time}</p>
                <h3 className="mt-1 text-3xl font-bold sm:text-4xl">{head}</h3>
                <p className="mt-4 max-w-md text-lg leading-relaxed text-white/85">{body}</p>
                <div className="mt-8 max-w-md lg:hidden"><Screen i={i} /></div>
              </motion.li>
            ))}
          </ol>
          <div className="hidden lg:block" aria-hidden>
            <div className="sticky top-[28vh]">
              <AnimatePresence mode="wait">
                <motion.div key={at} initial={{ opacity: 0, y: 40, rotate: 2 }} animate={{ opacity: 1, y: 0, rotate: 0 }} exit={{ opacity: 0, y: -30 }} transition={{ duration: .3 }}>
                  <Screen i={at} />
                </motion.div>
              </AnimatePresence>
            </div>
          </div>
        </div>
      </div>
    </section>
  )
}

/* ───────────── What generic hotel software buries ───────────── */
const LOCAL = [
  [IdCard, 'ID proofs at check-in', 'Occupants and their ID proofs are recorded once, and repeat guests are recognised.'],
  [Car, 'Vehicle numbers', 'Noted with the stay, so you know whose car is in the yard.'],
  [FileText, 'Form C for foreign guests', 'The details are captured with the check-in, not copied out later.'],
  [Clock, 'Your checkout rule', '24 hours from arrival, by the night, or fixed check-in and checkout times.'],
  [ReceiptIndianRupee, 'GST or non-GST bills', 'Choose what suits your lodge. Print the bill or share it.'],
  [WifiOff, 'Patchy internet is fine', 'The desk keeps taking bookings and bills offline, then syncs.'],
]
export function Lodges() {
  return (
    <section id="lodges" className="morning px-5 py-24 sm:py-32">
      <div className="mx-auto max-w-6xl">
        <Reveal>
          <h2 className={`${H2} max-w-3xl text-navy`}>Made for Indian hotels and lodges</h2>
          <p className="mt-4 max-w-xl text-lg text-muted">The everyday things your register and your desk staff deal with.</p>
        </Reveal>
        <ul className="mt-12 grid gap-x-12 sm:grid-cols-2 lg:grid-cols-3">
          {LOCAL.map(([Icon, t, d], n) => (
            <Reveal as="li" key={t} delay={(n % 3) * .1} className="group flex gap-4 border-t border-slate-200 py-7">
              <Icon size={28} strokeWidth={1.5} className="shrink-0 text-red transition-[scale,rotate] duration-300 group-hover:scale-125 group-hover:-rotate-6 motion-reduce:transition-none" aria-hidden />
              <div>
                <h3 className="text-xl font-bold text-navy">{t}</h3>
                <p className="mt-1.5 leading-relaxed text-muted">{d}</p>
              </div>
            </Reveal>
          ))}
        </ul>
      </div>
    </section>
  )
}

/* ───────────── Your rules: flip a setting, watch the bill follow ───────────── */
const OPTS = [
  ['ac', 'AC as an extra', 'Charged per night on top of the room rate, so one room serves fan and AC guests.'],
  ['sea', 'Sea facing', 'Price what a room has, and the rate follows.'],
  ['season', 'Season rate, +20%', 'Seasons have their own date range and percentage.'],
  ['off', 'Desk discount, 10%', 'Recorded when you book or bill. GST is worked out on the discounted amount.'],
  ['gst', 'GST bill', 'Switch off for a non-GST bill.'],
]
const rupee = (n) => `${n < 0 ? '− ' : ''}₹${Math.abs(Math.round(n)).toLocaleString('en-IN')}`

// Sample rates. Percentages apply to the running total, so GST sits on the discounted amount.
function billLines({ ac, sea, season, off, gst }) {
  const lines = [['Room, 2 nights', 4000]]
  const total = () => lines.reduce((s, [, v]) => s + v, 0)
  if (ac) lines.push(['AC, 2 nights', 800])
  if (sea) lines.push(['Sea facing', 600])
  if (season) lines.push(['Season +20%', total() * 0.2])
  if (off) lines.push(['Discount 10%', -total() * 0.1])
  if (gst) lines.push(['GST 5%', total() * 0.05])
  return { lines, total: total() }
}

export function Rules() {
  const [on, setOn] = useState({ ac: true, sea: false, season: false, off: false, gst: true })
  const { lines, total } = billLines(on)

  return (
    <section id="rules" className="px-5 py-24 sm:py-32">
      <div className="mx-auto max-w-6xl">
        <Reveal>
          <h2 className={`${H2} max-w-3xl text-navy`}>No two hotels bill alike. Set yours.</h2>
          <p className="mt-5 max-w-2xl text-lg text-muted">
            Bill 24 hours from arrival, by the night, or by fixed check-in and checkout times. Then switch these on and watch the bill change.
          </p>
        </Reveal>
        <div className="mt-12 grid items-start gap-10 lg:grid-cols-[1.2fr_1fr]">
          <Reveal as="ul" className="border-t-2 border-navy">
            {OPTS.map(([k, label, why]) => (
              <li key={k} className="border-b border-navy/15">
                <motion.button
                  role="switch" aria-checked={on[k]} onClick={() => setOn({ ...on, [k]: !on[k] })} whileTap={{ scale: .99 }}
                  className="flex w-full cursor-pointer items-center justify-between gap-6 py-5 text-left"
                >
                  <span>
                    <span className="font-display block text-xl font-bold">{label}</span>
                    <span className="mt-1 block text-muted">{why}</span>
                  </span>
                  <span className={`flex h-8 w-14 shrink-0 rounded-full p-1 transition-colors ${on[k] ? 'justify-end bg-red' : 'justify-start bg-slate-300'}`}>
                    <motion.span layout transition={{ type: 'spring', stiffness: 600, damping: 35 }} className="h-6 w-6 rounded-full bg-white shadow" />
                  </span>
                </motion.button>
              </li>
            ))}
          </Reveal>
          <Reveal delay={.15} className="rounded-3xl bg-navy p-6 text-white shadow-[0_30px_60px_-28px_rgba(10,58,107,.7)] sm:p-8 lg:sticky lg:top-28">
            <p className="font-display text-xl font-bold">{on.gst ? 'Tax invoice' : 'Bill'}</p>
            <ul className="mt-4">
              <AnimatePresence initial={false} mode="popLayout">
                {lines.map(([k, v]) => (
                  <motion.li key={k} layout initial={{ opacity: 0, x: -24 }} animate={{ opacity: 1, x: 0 }} exit={{ opacity: 0, x: 24 }}
                    className="flex justify-between border-b border-dashed border-white/25 py-3">
                    <span>{k}</span><span className="font-semibold tabular-nums">{rupee(v)}</span>
                  </motion.li>
                ))}
              </AnimatePresence>
            </ul>
            <motion.div layout className="mt-6 flex items-end justify-between" aria-live="polite">
              <span className="text-white/80">Total</span>
              <motion.span key={total} initial={{ scale: 1.15 }} animate={{ scale: 1 }} className="font-display origin-right text-5xl font-extrabold tabular-nums text-gold">{rupee(total)}</motion.span>
            </motion.div>
            <p className="mt-4 text-xs text-white/75">Sample figures. Every hotel sets its own rates and billing mode.</p>
          </Reveal>
        </div>
      </div>
    </section>
  )
}

/* ───────────── Every tool on one screen ───────────── */
const MORE = [
  [CalendarDays, 'Tape chart', 'Every room and date in one view.'],
  [IdCard, 'Guest register', 'ID proofs, vehicle numbers and Form C.'],
  [ReceiptIndianRupee, 'Billing', 'GST or non-GST, with seasons and discounts.'],
  [SprayCan, 'Housekeeping', 'Room cleaning and laundry, tracked.'],
  [Globe, 'Online booking sites', 'Connected through the channel manager.'],
  [MessageCircle, 'WhatsApp messages', 'Confirmations, reminders and bills.'],
  [QrCode, 'QR food ordering', 'Guests scan, the kitchen gets the order.'],
  [Wine, 'Bar billing', 'Bill bar orders or add them to the room.'],
  [PartyPopper, 'Events and functions', 'From first quote to final bill.'],
  [BarChart3, 'Reports and accounts', 'Occupancy, GST, profit and payroll.'],
  [WifiOff, 'Works without internet', 'Keep working offline, sync later.'],
  [MonitorSmartphone, 'Every device', 'Android, Windows and web.'],
]
export function More() {
  return (
    <section id="features" className="haze flex flex-col justify-center px-5 py-10 lg:min-h-[calc(100svh-4rem)]">
      <div className="mx-auto w-full max-w-6xl">
        <Reveal className="text-center">
          <h2 className="text-3xl font-extrabold leading-[1.05] text-navy sm:text-5xl">Everything in one login</h2>
          <p className="mt-2 text-muted sm:text-lg">Twelve tools your team would otherwise run separately.</p>
        </Reveal>
        <ul className="mt-7 grid grid-cols-2 gap-2.5 sm:gap-3 md:grid-cols-3 lg:grid-cols-4">
          {MORE.map(([Icon, t, d], n) => (
            <Reveal
              as="li" key={t} delay={(n % 4) * .06}
              className="group flex items-center gap-3 rounded-xl border border-slate-200 bg-white p-3 shadow-sm transition-[translate,border-color,box-shadow] duration-300 hover:-translate-y-1 hover:border-navy/30 hover:shadow-[0_18px_32px_-20px_rgba(10,58,107,.4)] motion-reduce:hover:translate-y-0 sm:p-4"
            >
              <span className="grid h-10 w-10 shrink-0 place-items-center rounded-lg bg-blush text-red transition-colors duration-300 group-hover:bg-red group-hover:text-white sm:h-11 sm:w-11"><Icon size={20} strokeWidth={1.75} aria-hidden /></span>
              <div>
                <h3 className="text-sm font-bold leading-tight text-navy sm:text-base">{t}</h3>
                <p className="mt-1 hidden text-sm leading-snug text-muted sm:block">{d}</p>
              </div>
            </Reveal>
          ))}
        </ul>
        <div className="mt-7 flex flex-col justify-center gap-3 sm:flex-row">
          <a href={`tel:${PHONES[0][1]}`} className="hidden min-h-12 items-center justify-center gap-2 rounded-full bg-red px-8 sm:inline-flex font-bold text-white hover:bg-red-deep">
            <Phone size={18} aria-hidden />Call for a free demo
          </a>
          <a href="#download" className="inline-flex min-h-12 items-center justify-center gap-2 rounded-full border-2 border-navy px-8 font-bold text-navy hover:bg-navy hover:text-white">
            Get the app <ChevronRight size={18} aria-hidden />
          </a>
        </div>
      </div>
    </section>
  )
}

/* ───────────── Roles ───────────── */
const ROLES = {
  Owner: ['You see the money', ['Rate chart and seasons', 'Occupancy, GST and profit reports', 'Staff roles and permissions']],
  Reception: ['Fast in, fast out', ['Visual tape chart', 'Guest register with ID and vehicles', 'Bills in seconds']],
  Kitchen: ['One queue, nothing else', ['Live order queue', 'Room and table orders', 'Added to the room bill']],
  Guest: ['No app to install', ['Room and table QR ordering', 'Order status on their phone', 'Feedback form after checkout']],
}
export function Roles() {
  const [tab, setTab] = useState('Owner')
  const [title, pts] = ROLES[tab]
  return (
    <section className="px-5 py-24 sm:py-32">
      <Reveal className="mx-auto max-w-4xl text-center">
        <h2 className={`${H2} text-navy`}>Everyone sees only their part</h2>
        <LayoutGroup>
          <div role="group" aria-label="Choose a role" className="mt-10 inline-flex max-w-full flex-wrap justify-center gap-1 rounded-3xl bg-blush p-1.5">
            {Object.keys(ROLES).map((r) => (
              <button key={r} aria-pressed={tab === r} onClick={() => setTab(r)}
                className={`relative min-h-11 cursor-pointer rounded-full px-6 font-semibold ${tab === r ? 'text-white' : 'text-ink'}`}>
                {tab === r && <motion.span layoutId="role" className="absolute inset-0 rounded-full bg-red" transition={{ type: 'spring', stiffness: 400, damping: 32 }} />}
                <span className="relative">{r}</span>
              </button>
            ))}
          </div>
        </LayoutGroup>
        <p className="mt-4 text-sm text-muted">Also captain, accountant, housekeeping, laundry and your own custom roles.</p>
        <div className="mt-10 min-h-56">
          <AnimatePresence mode="wait">
            <motion.div key={tab} initial={{ opacity: 0, y: 14 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -8 }} transition={{ duration: .2 }}>
              <h3 className="text-3xl font-bold text-red sm:text-5xl">{title}</h3>
              <ul className="mt-8 flex flex-col items-center gap-3 text-lg">
                {pts.map((p) => <li key={p} className="flex items-center gap-2"><Check size={18} className="text-red" aria-hidden />{p}</li>)}
              </ul>
            </motion.div>
          </AnimatePresence>
        </div>
      </Reveal>
    </section>
  )
}

/* ───────────── Download ───────────── */
// releases/latest always serves the newest stable installer (release.yml), so these never need editing per version.
const WINDOWS_URL = 'https://github.com/CHSM-App/hotel_Management/releases/latest/download/CheckinKaroSetup.exe'
const PLAY_URL = 'https://play.google.com/store/apps/details?id=com.vengurlatech.checkin_karo'
const Svg = ({ children, ...p }) => <svg viewBox="0 0 24 24" fill="currentColor" aria-hidden {...p}>{children}</svg>
const WindowsIcon = (p) => <Svg {...p}><path d="M2 4.6 10.6 3.4v8.1H2zM11.7 3.2 22 1.8v9.7H11.7zM2 12.6h8.6v8.1L2 19.5zM11.7 12.6H22v9.6l-10.3-1.4z" /></Svg>
const AndroidIcon = (p) => (
  <Svg {...p}>
    <path d="M5 9.2h14v8.3c0 .7-.5 1.2-1.2 1.2H16.5v3a1.4 1.4 0 0 1-2.8 0v-3h-3.4v3a1.4 1.4 0 0 1-2.8 0v-3H6.2c-.7 0-1.2-.5-1.2-1.2z" />
    <rect x="1.4" y="9.2" width="2.8" height="7.3" rx="1.4" />
    <rect x="19.8" y="9.2" width="2.8" height="7.3" rx="1.4" />
    <path d="M5.1 8.3c.2-2 1.3-3.6 3-4.6L6.9 1.8l.7-.4 1.2 1.9a8 8 0 0 1 6.4 0l1.2-1.9.7.4-1.2 1.9c1.7 1 2.8 2.6 3 4.6zM8.6 6.6a.8.8 0 1 0 0-1.6.8.8 0 0 0 0 1.6zm6.8 0a.8.8 0 1 0 0-1.6.8.8 0 0 0 0 1.6z" fillRule="evenodd" />
  </Svg>
)
const AppleIcon = (p) => <Svg {...p}><path d="M16.37 1.43c0 1.14-.47 2.22-1.18 3-.8.88-2.05 1.56-3.07 1.47-.13-1.1.42-2.27 1.11-3.02.77-.84 2.1-1.48 3.14-1.45zM20.6 17.2c-.57 1.3-.84 1.88-1.58 3.03-1.03 1.57-2.48 3.53-4.28 3.54-1.6.02-2.01-1.04-4.18-1.03-2.17.01-2.62 1.05-4.22 1.03-1.8-.01-3.17-1.78-4.2-3.35-2.88-4.39-3.18-9.54-1.4-12.28 1.26-1.95 3.25-3.09 5.12-3.09 1.9 0 3.1 1.05 4.68 1.05 1.53 0 2.46-1.05 4.66-1.05 1.66 0 3.42.91 4.68 2.47-4.11 2.26-3.45 8.13.72 9.68z" /></Svg>

const DEVICES = {
  windows: { Icon: WindowsIcon, small: 'Download for', name: 'Windows', href: WINDOWS_URL },
  android: { Icon: AndroidIcon, small: 'Get it on Google Play', name: 'Android', href: PLAY_URL, external: true },
  web: { Icon: Globe, small: 'Log in on the', name: 'Web', href: LOGIN_URL },
  iphone: { Icon: AppleIcon, small: 'Coming soon. Use the web', name: 'iPhone', href: LOGIN_URL },
}

// Which button gets the red. iPads and Macs have no app yet, so they get the browser.
function detectDevice() {
  const ua = navigator.userAgent
  if (/Android/i.test(ua)) return 'android'
  if (/iPhone/i.test(ua)) return 'iphone'
  return /Windows/i.test(ua) ? 'windows' : 'web'
}

// The same desk on a computer and a phone, with sample guests.
const TONE = { in: 'bg-[#1f63bd]', res: 'bg-[#c2312a]', out: 'bg-slate-400' }
const STAYS = [
  ['101', 'in', 1, 3, 'R. Naik'],
  ['102', 'res', 3, 3, 'Meera Kamat'],
  ['103', 'out', 1, 2, 'S. Parab'],
  ['201', 'in', 2, 4, 'A. Sawant'],
  ['202', 'res', 5, 2, 'J. Dsouza'],
]
const ARRIVALS = [['103', 'Meera Kamat', 'res'], ['101', 'R. Naik', 'in'], ['201', 'A. Sawant', 'in']]

function Devices() {
  return (
    <div className="relative mx-auto w-full max-w-3xl pb-4" aria-hidden>
      <div className="mr-8 rounded-2xl bg-ink p-2 shadow-[0_40px_60px_-34px_rgba(7,26,49,.7)] sm:mr-24 sm:p-2.5">
        <div className="overflow-hidden rounded-lg bg-white text-[10px]">
          <div className="flex items-center justify-between border-b border-slate-200 px-3 py-2">
            <b className="font-display text-sm text-navy">Tape chart</b>
            <span className="rounded bg-navy px-2 py-0.5 font-semibold text-white">Today</span>
          </div>
          <div className="grid grid-cols-[2.5rem_repeat(6,1fr)] border-b border-slate-100 py-1.5 text-center font-semibold text-muted">
            <span />{['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].map((d) => <span key={d}>{d}</span>)}
          </div>
          {STAYS.map(([room, st, start, span, guest]) => (
            <div key={room} className="grid grid-cols-[2.5rem_repeat(6,1fr)] items-center border-b border-slate-100 py-1.5 last:border-0">
              <b className="pl-3 text-ink">{room}</b>
              <span style={{ gridColumn: `${start + 1} / span ${span}` }} className={`mx-0.5 truncate rounded px-2 py-1 font-semibold text-white ${TONE[st]}`}>{guest}</span>
            </div>
          ))}
        </div>
      </div>
      <div className="absolute bottom-0 right-0 w-28 rounded-[1.6rem] bg-ink p-1.5 shadow-[0_30px_50px_-20px_rgba(7,26,49,.8)] sm:w-44">
        <div className="rounded-[1.25rem] bg-white p-2 pb-3 text-[10px] sm:p-3">
          <b className="font-display block text-xs text-navy sm:text-sm">Arrivals today</b>
          {ARRIVALS.map(([room, guest, st]) => (
            <div key={room} className="mt-2 flex items-center gap-1.5 rounded-lg bg-slate-50 p-1.5">
              <span className={`grid h-6 w-7 shrink-0 place-items-center rounded font-bold text-white ${TONE[st]}`}>{room}</span>
              <span className="truncate font-semibold text-ink">{guest}</span>
            </div>
          ))}
        </div>
      </div>
    </div>
  )
}

export function Download() {
  const [mine] = useState(detectDevice)

  return (
    <section id="download" className="haze flex scroll-mt-16 flex-col justify-center px-5 py-10 lg:min-h-[calc(100svh-4rem)]">
      <div className="mx-auto w-full max-w-5xl">
        <Reveal className="text-center">
          <h2 className="text-3xl font-extrabold leading-[1.05] text-navy sm:text-5xl">Take the front desk with you</h2>
          <p className="mt-2 text-muted sm:text-lg">One login on your computer, phone and browser.</p>
        </Reveal>
        <Reveal delay={.1} className="mt-7"><Devices /></Reveal>
        <Reveal as="ul" delay={.2} className="mt-7 grid grid-cols-2 gap-3 lg:grid-cols-4">
          {Object.entries(DEVICES).map(([k, { Icon, small, name, href, external }]) => (
            <li key={k}>
              <motion.a href={href} {...(external && { target: '_blank', rel: 'noreferrer' })} whileHover={{ y: -3 }} whileTap={{ scale: .97 }}
                className={`flex h-full min-h-16 items-center gap-3 rounded-2xl px-4 py-3 text-white transition-colors ${k === mine ? 'bg-red hover:bg-red-deep' : 'bg-ink hover:bg-navy'}`}>
                <Icon className="h-7 w-7 shrink-0" aria-hidden />
                <span className="leading-tight">
                  <span className="block text-xs text-white/80">{small}</span>
                  <span className="font-display block text-lg font-bold">{name}</span>
                </span>
              </motion.a>
            </li>
          ))}
        </Reveal>
      </div>
    </section>
  )
}

/* ───────────── FAQ ───────────── */
const FAQS = [
  ['Do guests need an app?', 'No. Guests scan a QR code to order food from their phone, and after checkout a WhatsApp link opens a short feedback form.'],
  ['Does it work with online booking sites?', 'Yes. Through the channel manager, your rooms and prices go to booking sites and their bookings come to your desk. Ask us which sites can be connected for your hotel.'],
  ['Can guests book or pay on my own page?', 'Guests can see rooms and rates and enquire from your public page or on WhatsApp, and your team confirms the booking. There is no online payment gateway.'],
  ['Can the desk work without internet?', 'Yes. The app keeps taking bookings, check-ins, checkouts and bills offline, and syncs when the connection returns.'],
  ['Is GST billing supported?', 'Yes. Pick GST or non-GST to suit your hotel and print bills instantly.'],
  ['Which devices does it run on?', 'An Android app, a Windows desktop app, and the web version in any browser. The iPhone app is coming soon.'],
]
export function Faq() {
  const [open, setOpen] = useState(0)
  return (
    <section id="faq" className="px-5 pb-24 sm:pb-32">
      <div className="mx-auto grid max-w-6xl gap-10 lg:grid-cols-[1fr_1.6fr]">
        <Reveal as="h2" className={`${H2} text-navy`}>Questions owners ask</Reveal>
        <Reveal delay={.1} className="border-t-2 border-navy">
          {FAQS.map(([q, a], i) => (
            <div key={q} className="border-b border-navy/15">
              <h3 className="text-lg font-bold">
                <button onClick={() => setOpen(open === i ? -1 : i)} aria-expanded={open === i} className="flex min-h-16 w-full cursor-pointer items-center justify-between gap-4 text-left">
                  {q}
                  <motion.span animate={{ rotate: open === i ? 45 : 0 }} className="shrink-0 text-red"><Plus aria-hidden /></motion.span>
                </button>
              </h3>
              <AnimatePresence initial={false}>
                {open === i && (
                  <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: 'auto', opacity: 1 }} exit={{ height: 0, opacity: 0 }} className="overflow-hidden">
                    <p className="pb-6 text-lg leading-relaxed text-muted">{a}</p>
                  </motion.div>
                )}
              </AnimatePresence>
            </div>
          ))}
        </Reveal>
      </div>
    </section>
  )
}

/* ───────────── Close: the three steps and the two numbers ───────────── */
export function Cta() {
  const button = 'flex min-h-14 items-center justify-center gap-3 rounded-xl text-lg font-bold'
  return (
    <section id="demo" className="px-5 py-20 sm:py-28">
      <Reveal className="ember mx-auto grid max-w-6xl items-center gap-10 rounded-[2rem] p-7 text-white sm:p-12 lg:grid-cols-[1.4fr_1fr] lg:gap-16 lg:p-16">
        <div>
          <h2 className="text-4xl font-extrabold leading-[1.05] sm:text-5xl">Call us. See it run your hotel.</h2>
          <ol className="mt-8 space-y-4">
            {['Call for a free demo', 'Add your rooms and rates', 'Start checking in'].map((s, i) => (
              <li key={s} className="flex items-center gap-4 text-lg font-semibold">
                <span className="grid h-9 w-9 shrink-0 place-items-center rounded-full border border-white/50 text-base">{i + 1}</span>{s}
              </li>
            ))}
          </ol>
        </div>
        <div className="space-y-3 rounded-2xl bg-white p-5 sm:p-7">
          {PHONES.map(([label, tel]) => (
            <motion.a key={tel} href={`tel:${tel}`} whileHover={{ y: -2 }} whileTap={{ scale: .98 }}
              className={`${button} border border-slate-200 text-navy tabular-nums hover:border-navy/40`}>
              <Phone size={20} className="text-red" aria-hidden />{label}
            </motion.a>
          ))}
          <motion.a href={WHATSAPP_URL} target="_blank" rel="noreferrer" whileHover={{ y: -2 }} whileTap={{ scale: .98 }}
            className={`${button} bg-red text-white hover:bg-red-deep`}>
            <MessageCircle size={20} aria-hidden />WhatsApp us
          </motion.a>
        </div>
      </Reveal>
    </section>
  )
}
