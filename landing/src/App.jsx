import { useRef, useState } from 'react'
import {
  motion, AnimatePresence, useScroll, useSpring, useTransform,
  useMotionValue, useMotionValueEvent,
} from 'framer-motion'
import { ArrowRight, Menu, X, LogIn, ReceiptIndianRupee, CheckCircle2, Mail, Phone, ArrowUp } from 'lucide-react'
import { Ticker, Story, Reasons, Features, Roles, RateDemo, Steps, Faq, Cta, ease, SUPPORT_EMAIL, PHONES, LOGIN_URL } from './Sections.jsx'
const LINKS = [
  ['Why us', '#why'], ['Features', '#features'], ['Try it', '#demo'], ['How it works', '#how'], ['FAQ', '#faq'],
]

/* ───────────── Navbar ───────────── */
function Navbar() {
  const [open, setOpen] = useState(false)
  const [stuck, setStuck] = useState(false)
  const { scrollY } = useScroll()
  useMotionValueEvent(scrollY, 'change', (y) => setStuck(y > 24))

  return (
    <header className="fixed inset-x-0 top-0 z-50">
      <motion.nav
        initial={{ y: -24, opacity: 0 }} animate={{ y: 0, opacity: 1 }} transition={{ duration: .6, ease }}
        className={`mx-auto mt-3 flex max-w-6xl items-center justify-between rounded-2xl px-4 py-2.5 transition-all duration-300 sm:px-5
          ${stuck || open ? 'bg-ink/80 shadow-2xl shadow-black/20 ring-1 ring-white/10 backdrop-blur-xl' : 'bg-transparent'}`}
        aria-label="Primary"
      >
        <a href="#top" className="flex items-center gap-2.5" aria-label="Checkin Karo home">
          <img src="/logo.png" alt="" className="h-9 w-9 rounded-lg bg-white p-0.5" />
          <span className="font-display text-lg font-semibold text-white">CheckIn<span className="text-gold">Karo</span></span>
        </a>

        <ul className="hidden items-center gap-1 md:flex">
          {LINKS.map(([l, h]) => (
            <li key={h}>
              <motion.a href={h} whileHover={{ y: -1 }} className="rounded-lg px-3 py-2 text-sm text-white/70 transition-colors hover:text-white">{l}</motion.a>
            </li>
          ))}
        </ul>

        <div className="flex items-center gap-2">
          {/* Login → the admin app at /login */}
          <motion.a
            href={LOGIN_URL} whileHover={{ scale: 1.04 }} whileTap={{ scale: .96 }}
            className="btn-crimson inline-flex min-h-11 items-center gap-2 rounded-xl px-4 text-sm"
          >
            <LogIn size={16} aria-hidden /> Login
          </motion.a>
          <button
            className="grid h-11 w-11 place-items-center rounded-xl text-white hover:bg-white/10 md:hidden"
            onClick={() => setOpen(!open)} aria-label={open ? 'Close menu' : 'Open menu'} aria-expanded={open}
          >
            {open ? <X size={22} /> : <Menu size={22} />}
          </button>
        </div>
      </motion.nav>

      <AnimatePresence>
        {open && (
          <motion.div
            initial={{ opacity: 0, y: -8, height: 0 }} animate={{ opacity: 1, y: 0, height: 'auto' }} exit={{ opacity: 0, y: -8, height: 0 }}
            transition={{ duration: .25, ease }}
            className="mx-3 mt-2 overflow-hidden rounded-2xl bg-ink/95 ring-1 ring-white/10 backdrop-blur-xl md:hidden"
          >
            <ul className="p-3">
              {LINKS.map(([l, h]) => (
                <li key={h}><a href={h} onClick={() => setOpen(false)} className="block rounded-xl px-4 py-3 text-white/80 hover:bg-white/5">{l}</a></li>
              ))}
            </ul>
          </motion.div>
        )}
      </AnimatePresence>

    </header>
  )
}

/* ───────────── Hero ───────────── */
// Same four statuses and hues as the real tape chart in the admin app.
const ST = {
  in:  { label: 'Checked in',  cls: 'bg-gradient-to-b from-[#2f7fe4] to-[#1f63bd] text-white' },
  res: { label: 'Reserved',    cls: 'bg-gradient-to-b from-[#e0453c] to-[#c2312a] text-white' },
  out: { label: 'Checked out', cls: 'bg-gradient-to-b from-[#8695a3] to-[#6f7e8c] text-white' },
  vac: { label: 'Vacant',      cls: 'bg-[#e8f5ec] text-[#3d7a58] ring-1 ring-inset ring-[#9fcfb2]' },
}
const DAYS = [['Mon', 24], ['Tue', 25], ['Wed', 26], ['Thu', 27], ['Fri', 28], ['Sat', 29], ['Sun', 30]]
const TODAY = 2
// Each row is 7 nights: [status, nights, guest]
const TAPE = [
  ['101', [['out', 2, 'Ananya Patil'], ['in', 4, 'Dr. Rohan Naik'], ['vac', 1]]],
  ['102', [['vac', 1], ['res', 3, 'Mr. Aarav Desai'], ['vac', 3]]],
  ['103', [['in', 3, 'Meera Kamat'], ['vac', 2], ['res', 2, 'Sawant']]],
  ['201', [['out', 1, 'Iyer'], ['vac', 2], ['in', 4, 'Mrs. Vaishnavi Gawade']]],
  ['202', [['res', 2, 'Kabir Joshi'], ['vac', 1], ['res', 3, 'Ishaan Parab'], ['vac', 1]]],
  ['203', [['in', 5, 'Mr. & Mrs. Siddharth Mestry'], ['vac', 2]]],
]

function Tape() {
  return (
    <div className="rounded-xl bg-white p-2.5 ring-1 ring-black/5 sm:p-3">
      <div className="grid grid-cols-[2.4rem_repeat(7,1fr)] gap-x-1 pb-2 text-center">
        <span />
        {DAYS.map(([d, n], i) => (
          <span key={d} className={`rounded-md py-0.5 text-[9px] leading-tight sm:text-[10px] ${i === TODAY ? 'bg-navy font-semibold text-white' : 'text-slate-body'}`}>
            {d}<b className="block text-[11px] sm:text-xs">{n}</b>
          </span>
        ))}
      </div>
      <div className="space-y-1">
        {TAPE.map(([room, segs], r) => {
          let col = 0
          return (
            <div key={room} className="grid grid-cols-[2.4rem_repeat(7,1fr)] items-center gap-x-1">
              <span className="text-xs font-semibold text-navy">{room}</span>
              {segs.map(([st, n, guest], i) => {
                const start = col + 2; col += n
                return (
                  <motion.div
                    key={i} title={ST[st].label}
                    style={{ gridColumn: `${start} / span ${n}`, originX: 0 }}
                    initial={{ scaleX: 0, opacity: 0 }} animate={{ scaleX: 1, opacity: 1 }}
                    transition={{ duration: .6, delay: .8 + r * .1 + i * .06, ease }}
                    className={`flex h-6 items-center truncate rounded-md px-1.5 text-[9px] font-medium sm:h-7 sm:text-[10px] ${ST[st].cls}`}
                  >{guest}</motion.div>
                )
              })}
            </div>
          )
        })}
      </div>
      <ul className="mt-3 flex flex-wrap justify-center gap-x-3 gap-y-1 border-t border-black/5 pt-2.5">
        {Object.values(ST).map((s) => (
          <li key={s.label} className="flex items-center gap-1.5 text-[10px] text-slate-body">
            <i className={`h-2.5 w-2.5 rounded-[3px] ${s.cls}`} />{s.label}
          </li>
        ))}
      </ul>
    </div>
  )
}

function Dashboard() {
  // Gesture: card tilts toward the pointer, springs back on leave.
  const rx = useMotionValue(0), ry = useMotionValue(0)
  const srx = useSpring(rx, { stiffness: 150, damping: 18 }), sry = useSpring(ry, { stiffness: 150, damping: 18 })
  const move = (e) => {
    const r = e.currentTarget.getBoundingClientRect()
    ry.set(((e.clientX - r.left) / r.width - .5) * 10)
    rx.set(-((e.clientY - r.top) / r.height - .5) * 10)
  }
  const reset = () => { rx.set(0); ry.set(0) }

  return (
    <div style={{ perspective: 1200 }} onPointerMove={move} onPointerLeave={reset} className="relative">
      <motion.div
        style={{ rotateX: srx, rotateY: sry, transformStyle: 'preserve-3d' }}
        initial={{ opacity: 0, y: 40, scale: .96 }} animate={{ opacity: 1, y: 0, scale: 1 }} transition={{ duration: .9, delay: .3, ease }}
        className="rounded-3xl bg-white/[.06] p-2 ring-1 ring-white/15 backdrop-blur-sm"
      >
        <div className="overflow-hidden rounded-2xl bg-paper shadow-2xl shadow-black/40">
          <div className="flex items-center gap-1.5 bg-navy px-4 py-2.5">
            <i className="h-2.5 w-2.5 rounded-full bg-red-400" /><i className="h-2.5 w-2.5 rounded-full bg-yellow-400" /><i className="h-2.5 w-2.5 rounded-full bg-green-400" />
            <span className="mx-auto text-[11px] font-medium text-white/50">Konkan Pearl Residency · Tape chart · Nov 2026</span>
          </div>
          <div className="grid gap-4 p-4 sm:p-5">
            <div className="grid grid-cols-3 gap-3 text-center">
              {[['Occupancy', '82%'], ['Today in', '6'], ['Collected', '₹38,400']].map(([k, v]) => (
                <div key={k} className="rounded-xl bg-white p-3 ring-1 ring-black/5">
                  <p className="text-[10px] uppercase tracking-wider text-slate-body">{k}</p>
                  <p className="font-display text-xl font-semibold text-navy">{v}</p>
                </div>
              ))}
            </div>
            <Tape />
          </div>
        </div>
      </motion.div>

      {/* Floating chips sit on a different Z plane for depth */}
      <motion.div
        style={{ translateZ: 60 }} animate={{ y: [0, -8, 0] }} transition={{ repeat: Infinity, duration: 5, ease: 'easeInOut' }}
        className="absolute -top-5 right-4 hidden items-center gap-2.5 rounded-2xl bg-white px-3.5 py-2.5 shadow-xl shadow-black/25 sm:flex"
      >
        <span className="grid h-8 w-8 place-items-center rounded-lg bg-emerald-50 text-emerald-600"><CheckCircle2 size={18} /></span>
        <span className="text-xs"><b className="block text-navy">Room 204 checked in</b><span className="text-slate-body">ID + vehicle recorded</span></span>
      </motion.div>
      <motion.div
        style={{ translateZ: 80 }} animate={{ y: [0, 9, 0] }} transition={{ repeat: Infinity, duration: 6, ease: 'easeInOut', delay: .8 }}
        className="absolute -bottom-5 left-4 hidden items-center gap-2.5 rounded-2xl bg-white px-3.5 py-2.5 shadow-xl shadow-black/25 sm:flex"
      >
        <span className="grid h-8 w-8 place-items-center rounded-lg bg-amber-50 text-amber-600"><ReceiptIndianRupee size={18} /></span>
        <span className="text-xs"><b className="block text-navy">GST invoice · ₹3,540</b><span className="text-slate-body">Ready to print / share</span></span>
      </motion.div>
    </div>
  )
}

function Hero() {
  const ref = useRef(null)
  const { scrollYProgress } = useScroll({ target: ref, offset: ['start start', 'end start'] })
  const glowY = useTransform(scrollYProgress, [0, 1], ['0%', '40%'])
  const copyY = useTransform(scrollYProgress, [0, 1], ['0%', '12%'])
  const fade = useTransform(scrollYProgress, [0, .8], [1, 0])

  const words = ['Check', 'in', 'guests', 'in', 'seconds.']
  return (
    <section id="top" ref={ref} className="grain relative isolate overflow-hidden bg-ink pb-24 pt-32 text-white sm:pt-40">
      <motion.div style={{ y: glowY }} aria-hidden className="absolute inset-0 -z-10">
        <div className="absolute -left-40 -top-40 h-[34rem] w-[34rem] rounded-full bg-royal/40 blur-[120px]" />
        <div className="absolute -right-32 top-40 h-[28rem] w-[28rem] rounded-full bg-crimson/25 blur-[130px]" />
      </motion.div>

      <div className="mx-auto grid max-w-6xl items-center gap-14 px-5 lg:grid-cols-[1.05fr_1fr]">
        <motion.div style={{ y: copyY, opacity: fade }}>

          <h1 className="font-display text-[2.6rem] font-semibold leading-[1.05] sm:text-6xl lg:text-[4.3rem]" aria-label="Check in guests in seconds.">
            {words.map((w, i) => (
              <span key={i} className="mr-[.25em] inline-block overflow-hidden align-bottom" aria-hidden>
                <motion.span
                  className={`inline-block ${i > 2 ? 'text-gold-soft' : ''}`}
                  initial={{ y: '110%' }} animate={{ y: 0 }} transition={{ duration: .8, delay: .15 + i * .08, ease }}
                >{w}</motion.span>
              </span>
            ))}
          </h1>

          <motion.p
            initial={{ opacity: 0, y: 16 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: .7, delay: .75, ease }}
            className="mt-6 max-w-xl text-lg leading-relaxed text-white/70"
          >
            Bookings, billing, rooms and reports in one app — with flexible check-in cycles, GST or non-GST bills and automatic WhatsApp alerts for your guests.
          </motion.p>

          <motion.div
            initial={{ opacity: 0, y: 16 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: .7, delay: .9, ease }}
            className="mt-9 flex flex-wrap items-center gap-3"
          >
            <motion.a href={`tel:${PHONES[0][1]}`} whileHover={{ scale: 1.04 }} whileTap={{ scale: .96 }} className="btn-crimson group inline-flex min-h-12 items-center gap-2 rounded-xl px-6">
              Call for a free demo <ArrowRight size={18} className="transition-transform group-hover:translate-x-1" aria-hidden />
            </motion.a>
            <motion.a href={LOGIN_URL} whileHover={{ scale: 1.03 }} whileTap={{ scale: .97 }} className="inline-flex min-h-12 items-center gap-2 rounded-xl px-6 font-medium text-white ring-1 ring-white/25 hover:bg-white/8">
              <LogIn size={17} aria-hidden /> Owner login
            </motion.a>
          </motion.div>

          <motion.ul
            initial={{ opacity: 0 }} animate={{ opacity: 1 }} transition={{ delay: 1.2 }}
            className="mt-10 flex flex-wrap gap-x-6 gap-y-2 text-sm text-white/55"
          >
            {['GST or non-GST bills', 'Works without internet at the desk', 'Automatic WhatsApp alerts'].map((t) => (
              <li key={t} className="flex items-center gap-2"><CheckCircle2 size={15} className="text-gold" aria-hidden />{t}</li>
            ))}
          </motion.ul>
        </motion.div>

        <Dashboard />
      </div>
    </section>
  )
}

/* ───────────── Footer ───────────── */
function FooterCol({ title, children }) {
  return (
    <div>
      <p className="text-xs font-semibold uppercase tracking-[.18em] text-white/40">{title}</p>
      <ul className="mt-5 space-y-3 text-sm">{children}</ul>
    </div>
  )
}
const fl = 'inline-flex items-center gap-2 text-white/65 transition-colors hover:text-white'

function Footer() {
  return (
    <footer className="relative bg-ink text-white/60">
      <div className="h-px bg-gradient-to-r from-transparent via-gold/60 to-transparent" aria-hidden />
      <div className="mx-auto max-w-6xl px-5 pb-8 pt-16">
        <div className="grid gap-12 lg:grid-cols-[1.5fr_1fr_1fr_1.2fr]">
          <div>
            <a href="#top" className="inline-flex items-center gap-2.5" aria-label="CheckInKaro home">
              <img src="/logo.png" alt="" className="h-10 w-10 rounded-xl bg-white p-0.5" />
              <span className="font-display text-2xl font-semibold text-white">CheckIn<span className="text-gold">Karo</span></span>
            </a>
            <p className="mt-5 max-w-xs text-sm leading-relaxed">Hotel management software. Bookings, billing, rooms and reports in one app.</p>
            <ul className="mt-6 flex flex-wrap gap-2" aria-label="Available on">
              {['Android', 'Windows', 'Web'].map((d) => (
                <li key={d} className="rounded-full px-3 py-1 text-xs font-medium text-white/70 ring-1 ring-white/15">{d}</li>
              ))}
            </ul>
          </div>

          <FooterCol title="Product">
            {LINKS.map(([l, h]) => <li key={h}><a href={h} className={fl}>{l}</a></li>)}
          </FooterCol>

          <FooterCol title="Account">
            <li><a href={LOGIN_URL} className="inline-flex items-center gap-2 font-semibold text-gold-soft transition-colors hover:text-gold"><LogIn size={16} aria-hidden />Login</a></li>
            <li><a href="/privacy" className={fl}>Privacy policy</a></li>
            <li><a href="/help" className={fl}>Help center</a></li>
          </FooterCol>

          <FooterCol title="Call us for a free demo">
            {PHONES.map(([label, tel]) => (
              <li key={tel}><a href={`tel:${tel}`} className={fl}><Phone size={16} className="text-gold" aria-hidden />{label}</a></li>
            ))}
            <li><a href={`mailto:${SUPPORT_EMAIL}`} className={fl}><Mail size={16} className="text-gold" aria-hidden />{SUPPORT_EMAIL}</a></li>
          </FooterCol>
        </div>

        <div className="mt-14 flex flex-col gap-4 border-t border-white/10 pt-6 text-xs sm:flex-row sm:items-center sm:justify-between">
          <p>© {new Date().getFullYear()} CheckInKaro · A product of <b className="font-semibold text-white/80">Vengurla Tech Private Limited</b>. All rights reserved.</p>
          <motion.a href="#top" whileHover={{ y: -2 }} className="inline-flex min-h-11 items-center gap-2 self-start rounded-lg px-3 text-white/70 ring-1 ring-white/15 hover:text-white sm:self-auto">
            Back to top <ArrowUp size={14} aria-hidden />
          </motion.a>
        </div>
      </div>
    </footer>
  )
}

export default function App() {
  return (
    <>
      <Navbar />
      <main>
        <Hero />
        <Ticker />
        <Story />
        <Reasons />
        <Features />
        <Roles />
        <RateDemo />
        <Steps />
        <Faq />
        <Cta />
      </main>
      <Footer />
    </>
  )
}
