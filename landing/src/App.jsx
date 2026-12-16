import { useEffect, useState } from 'react'
import { motion, AnimatePresence, useScroll, useTransform, useReducedMotion } from 'framer-motion'
import { Menu, X, Phone, Mail, Check, MessageCircle } from 'lucide-react'
import Chart from './Chart.jsx'
import { Highlights, Day, Lodges, Rules, More, Roles, Download, Faq, Cta, SUPPORT_EMAIL, PHONES, LOGIN_URL, WHATSAPP_URL } from './Sections.jsx'
import reception from './assets/hero-reception.webp'
import logoWide from './assets/logo-wide.png'

const LINKS = [['A day at the desk', '#day'], ['Billing', '#rules'], ['Features', '#features'], ['Download', '#download'], ['FAQ', '#faq']]

function Navbar() {
  const [open, setOpen] = useState(false)
  const [active, setActive] = useState('')

  // The section crossing the middle of the screen owns the underline.
  useEffect(() => {
    const seen = new IntersectionObserver(
      (entries) => entries.forEach((e) => e.isIntersecting && setActive(`#${e.target.id}`)),
      { rootMargin: '-45% 0px -54% 0px' },
    )
    document.querySelectorAll(['#top', ...LINKS.map(([, h]) => h)].join()).forEach((el) => seen.observe(el))
    return () => seen.disconnect()
  }, [])

  return (
    <header className={`fixed inset-x-0 top-0 z-50 border-b border-red/15 bg-white transition-shadow duration-300 ${active && active !== '#top' ? 'shadow-[0_10px_30px_-18px_rgba(10,58,107,.45)]' : ''}`}>
      <nav aria-label="Primary" className="mx-auto flex h-16 max-w-6xl items-center justify-between gap-3 px-5">
        <a href="#top" className="flex items-center gap-2.5" aria-label="Checkin Karo home">
          <img src="/logo.png" alt="" width="36" height="36" className="h-9 w-9" />
          <span className="font-display text-lg font-extrabold text-navy">Checkin Karo</span>
        </a>
        <ul className="hidden gap-5 font-medium md:flex lg:gap-8">
          {LINKS.map(([l, h]) => (
            <li key={h} className="relative">
              <a href={h} aria-current={active === h ? 'location' : undefined} className={`transition-colors hover:text-red ${active === h ? 'text-red' : ''}`}>{l}</a>
              {active === h && <motion.span layoutId="nav-line" className="absolute inset-x-0 -bottom-1.5 h-0.5 rounded-full bg-red" transition={{ type: 'spring', stiffness: 380, damping: 32 }} />}
            </li>
          ))}
        </ul>
        <div className="flex items-center gap-1">
          <a href={LOGIN_URL} className="inline-flex min-h-11 items-center rounded-full bg-red px-6 font-semibold text-white hover:bg-red-deep">Login</a>
          <button onClick={() => setOpen(!open)} aria-expanded={open} aria-label={open ? 'Close menu' : 'Open menu'}
            className="grid h-11 w-11 place-items-center text-navy md:hidden">
            {open ? <X /> : <Menu />}
          </button>
        </div>
      </nav>
      <AnimatePresence>
        {open && (
          <motion.ul initial={{ height: 0 }} animate={{ height: 'auto' }} exit={{ height: 0 }} className="overflow-hidden bg-white md:hidden">
            {LINKS.map(([l, h]) => <li key={h}><a href={h} onClick={() => setOpen(false)} className="block border-t border-blush px-5 py-4 font-medium">{l}</a></li>)}
          </motion.ul>
        )}
      </AnimatePresence>
    </header>
  )
}

const EASE = [0.22, 1, 0.36, 1]
const rise = (delay) => ({ initial: { opacity: 0, y: 24 }, animate: { opacity: 1, y: 0 }, transition: { duration: .8, delay, ease: EASE } })

function Hero() {
  const still = useReducedMotion()
  const { scrollY } = useScroll()
  // The photo drifts slower than the page; the app window settles flat as it arrives.
  const drift = useTransform(scrollY, [0, 800], [0, still ? 0 : 140])
  const tilt = useTransform(scrollY, [0, 360], [still ? 0 : 10, 0])

  return (
    <section id="top" className="relative pt-16">
      <div className="relative isolate overflow-hidden bg-navy pb-44 text-white sm:pb-56">
        {/* Photo: Neon Wang on Unsplash (Unsplash licence) */}
        <motion.img
          src={reception} alt="" width="2200" height="1650" fetchPriority="high"
          style={{ y: drift }} initial={{ scale: 1.08 }} animate={{ scale: 1 }} transition={{ duration: 1.6, ease: EASE }}
          className="absolute inset-0 -z-20 h-full w-full object-cover object-[60%_55%]"
        />
        {/* dark enough on the text side for contrast, clear over the desk */}
        <div aria-hidden className="absolute inset-0 -z-10 bg-[#071a31]/70 lg:bg-transparent lg:bg-[linear-gradient(90deg,rgba(7,26,49,.95)_0%,rgba(7,26,49,.86)_40%,rgba(7,26,49,.28)_72%,rgba(7,26,49,.12)_100%)]" />

        {/* lamp light over the desk, and the photo settling into the navy below */}
        <div aria-hidden className="lamp -right-40 -top-24 -z-10 h-[34rem] w-[34rem] lg:right-[4%]" />
        <div aria-hidden className="absolute inset-x-0 bottom-0 -z-10 h-64 bg-gradient-to-t from-[#061a34] to-transparent" />

        <div className="mx-auto max-w-6xl px-5 pt-16 sm:pt-24">
          <div className="max-w-2xl">
            <motion.h1 {...rise(.05)} className="text-[2.75rem] font-extrabold leading-[1.02] sm:text-6xl lg:text-7xl">
              Run your whole hotel from one screen.
            </motion.h1>
            <motion.p {...rise(.15)} className="mt-6 max-w-xl text-lg leading-relaxed text-white/90 sm:text-xl">
              Bookings, check-in, bills, food orders and reports for hotels and lodges. The desk keeps working when the internet doesn't.
            </motion.p>
            <motion.div {...rise(.25)} className="mt-9 flex flex-col gap-3 sm:flex-row">
              <motion.a href={`tel:${PHONES[0][1]}`} whileHover={{ y: -3 }} whileTap={{ scale: .97 }}
                className="inline-flex min-h-14 items-center justify-center gap-2.5 rounded-full bg-red px-8 text-lg font-bold">
                <Phone size={20} aria-hidden /> Call for a free demo
              </motion.a>
              <motion.a href={WHATSAPP_URL} target="_blank" rel="noreferrer" whileHover={{ y: -3 }} whileTap={{ scale: .97 }}
                className="inline-flex min-h-14 items-center justify-center gap-2.5 rounded-full bg-white px-8 text-lg font-bold text-navy">
                <MessageCircle size={20} aria-hidden /> WhatsApp us
              </motion.a>
              <a href="#chart" className="inline-flex min-h-14 items-center justify-center px-3 font-semibold underline underline-offset-4">Try the room chart</a>
            </motion.div>
            <motion.ul {...rise(.35)} className="mt-8 flex flex-wrap gap-x-6 gap-y-2 text-sm font-medium">
              {['AI ID scan at check-in', 'OTA channel manager', 'Booking page with 0% commission', 'GST or non-GST bills', 'Android, Windows and web · iPhone coming soon'].map((t) => (
                <li key={t} className="flex items-center gap-1.5"><Check size={16} aria-hidden />{t}</li>
              ))}
            </motion.ul>
          </div>
        </div>
      </div>

      <div id="chart" className="relative -mt-32 scroll-mt-20 px-3 pb-16 sm:-mt-40 sm:px-5" style={{ perspective: 1600 }}>
        <motion.div {...rise(.45)} className="mx-auto max-w-6xl">
          <motion.div style={{ rotateX: tilt, transformOrigin: 'top center' }}>
            <Chart />
          </motion.div>
        </motion.div>
      </div>
    </section>
  )
}

function Footer() {
  const link = 'inline-flex min-h-9 items-center gap-2 hover:text-white'
  return (
    <footer className="bg-[#061a34] px-5 pb-24 pt-16 text-white/80 md:pb-8">
      <div className="mx-auto max-w-6xl">
        <div className="grid gap-10 md:grid-cols-[1.6fr_1fr_1.2fr]">
          <div>
            <img src={logoWide} alt="Checkin Karo" width="900" height="208" className="h-16 w-auto" />
            <p className="mt-4 max-w-xs">Hotel management software for Android, Windows and web. iPhone coming soon.</p>
          </div>
          <ul>
            <li><a href={LOGIN_URL} className={link}>Login</a></li>
            <li><a href="/privacy" className={link}>Privacy policy</a></li>
            <li><a href="/help" className={link}>Help center</a></li>
          </ul>
          <ul>
            {PHONES.map(([label, tel]) => <li key={tel}><a href={`tel:${tel}`} className={link}><Phone size={16} aria-hidden />{label}</a></li>)}
            <li><a href={`mailto:${SUPPORT_EMAIL}`} className={link}><Mail size={16} aria-hidden />{SUPPORT_EMAIL}</a></li>
          </ul>
        </div>
        <p className="mt-12 border-t border-white/15 pt-6 text-sm">© {new Date().getFullYear()} Checkin Karo, a product of Vengurla Tech Private Limited. All rights reserved.</p>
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
        <Day />
        <Highlights />
        <Lodges />
        <Rules />
        <More />
        <Roles />
        <Download />
        <Faq />
        <Cta />
      </main>
      <Footer />
      <div className="fixed inset-x-0 bottom-0 z-40 grid grid-cols-2 gap-2 border-t border-slate-200 bg-white p-2 md:hidden">
        <a href={`tel:${PHONES[0][1]}`} className="inline-flex min-h-12 items-center justify-center gap-2 rounded-full bg-red font-bold text-white"><Phone size={18} aria-hidden />Call</a>
        <a href={WHATSAPP_URL} target="_blank" rel="noreferrer" className="inline-flex min-h-12 items-center justify-center gap-2 rounded-full bg-navy font-bold text-white"><MessageCircle size={18} aria-hidden />WhatsApp</a>
      </div>
    </>
  )
}
