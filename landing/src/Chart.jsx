import { Fragment, useState } from 'react'
import { motion, AnimatePresence, LayoutGroup } from 'framer-motion'
import { Search, X, Plus } from 'lucide-react'

/* A working miniature of the product's tape chart, in its colours: green vacant
   cells, red reserved, blue checked in, grey checked out. Tap a free cell to book,
   tap a booking to act on it, drag (or arrow keys) to move it. No double booking. */
const SECTIONS = [['Standard', ['101', '102', '103']], ['Deluxe AC', ['201', '202']]]
const ROOMS = SECTIONS.flatMap(([, r]) => r)
const TODAY = 2
const DATES = Array.from({ length: 7 }, (_, i) => { const d = new Date(); d.setDate(d.getDate() + i - TODAY); return d })
const wd = (i) => DATES[i].toLocaleDateString('en-IN', { weekday: 'short' })
const label = (i) => `${wd(i)} ${DATES[i].getDate()}`
// a stay can run past the visible week, so checkout is worked out rather than looked up
const onDate = (i) => new Date(DATES[0].getFullYear(), DATES[0].getMonth(), DATES[0].getDate() + i)
  .toLocaleDateString('en-IN', { weekday: 'short', day: 'numeric', month: 'short' })
const ST = {
  res: ['Reserved', 'bg-gradient-to-b from-[#e0453c] to-[#c2312a] text-white'],
  in: ['Checked in', 'bg-gradient-to-b from-[#2f7fe4] to-[#1f63bd] text-white'],
  out: ['Checked out', 'bg-gradient-to-b from-[#8695a3] to-[#6f7e8c] text-white'],
}
const VACANT = 'bg-[#e8f5ec] ring-1 ring-inset ring-[#9fcfb2]'
const START = [
  { id: 1, room: '101', day: 0, len: 2, who: 'Ananya', st: 'out' },
  { id: 2, room: '101', day: 2, len: 4, who: 'Rohan Naik', st: 'in' },
  { id: 3, room: '102', day: 2, len: 3, who: 'Aarav Desai', st: 'res' },
  { id: 4, room: '103', day: 0, len: 3, who: 'Meera Kamat', st: 'in' },
  { id: 5, room: '103', day: 5, len: 2, who: 'Sawant', st: 'res' },
  { id: 6, room: '201', day: 1, len: 4, who: 'V. Gawade', st: 'in' },
  { id: 7, room: '202', day: 3, len: 2, who: 'Kabir Joshi', st: 'res' },
]
const HINT = 'Tap a green cell to book it. Tap a booking to check in or out. Drag to move.'
const covers = (s, room, day) => s.room === room && day >= s.day && day < s.day + s.len

export default function Chart() {
  const [stays, setStays] = useState(START)
  const [msg, setMsg] = useState({ text: HINT })
  const [cat, setCat] = useState('All')
  const [q, setQ] = useState('')
  const [picked, setPicked] = useState(null)
  const [peek, setPeek] = useState(null) // booking under the pointer or keyboard focus
  const sel = stays.find((s) => s.id === picked)
  const say = (text, bad) => setMsg({ text, bad })

  function move(s, room, day) {
    day = Math.min(7 - s.len, Math.max(0, day))
    if (s.st === 'out') return say(`${s.who} has checked out, so this stay stays put.`, true)
    if (s.st === 'in') day = s.day // a guest who is in can change rooms, not dates
    else if (day < TODAY) return say('Not moved. That date has passed.', true)
    if (room === s.room && day === s.day) return
    const clash = stays.find((o) => o.id !== s.id && o.room === room && day < o.day + o.len && o.day < day + s.len)
    if (clash) return say(`Not moved. Room ${room} is already booked by ${clash.who} on those nights.`, true)
    setStays(stays.map((o) => (o.id === s.id ? { ...o, room, day } : o)))
    say(`${s.who} moved to room ${room} from ${label(day)}.`)
  }

  function drop(s, e, info, el) {
    // the row is whatever cell sits under the pointer; the day follows the distance dragged
    const cell = document.elementsFromPoint(e.clientX, e.clientY).find((n) => n.dataset.room)
    if (!cell) return
    move(s, cell.dataset.room, s.day + Math.round(info.offset.x / cell.offsetWidth))
  }

  function book(room, day) {
    if (day < TODAY) return say('That date has passed. Pick today or later.', true)
    const id = Math.max(...stays.map((s) => s.id), 0) + 1
    setStays([...stays, { id, room, day, len: 1, who: 'New guest', st: 'res' }])
    setPicked(id)
    say(`Room ${room} reserved for ${label(day)}.`)
  }

  function setStatus(st, text) {
    setStays(stays.map((s) => (s.id === sel.id ? { ...s, st } : s)))
    say(text)
  }

  const keys = { ArrowUp: [-1, 0], ArrowDown: [1, 0], ArrowLeft: [0, -1], ArrowRight: [0, 1] }
  function onKey(e, s) {
    if (!keys[e.key]) return
    e.preventDefault()
    const [r, d] = keys[e.key]
    move(s, ROOMS[Math.min(ROOMS.length - 1, Math.max(0, ROOMS.indexOf(s.room) + r))], s.day + d)
  }

  const todays = ROOMS.map((r) => stays.find((s) => covers(s, r, TODAY) && s.st !== 'out'))
  const counts = [
    ['Vacant', todays.filter((s) => !s).length, VACANT],
    ['Reserved', todays.filter((s) => s?.st === 'res').length, ST.res[1]],
    ['Checked in', todays.filter((s) => s?.st === 'in').length, ST.in[1]],
  ]
  const needle = q.trim().toLowerCase()
  const found = needle ? stays.filter((s) => s.who.toLowerCase().includes(needle)) : []
  const cols = 'grid grid-cols-[2.75rem_repeat(7,minmax(0,1fr))] sm:grid-cols-[5rem_repeat(7,minmax(0,1fr))]'

  return (
    <div className="rounded-[1.75rem] bg-white/60 p-1.5 shadow-[0_40px_90px_-30px_rgba(10,58,107,.4)] ring-1 ring-navy/10 backdrop-blur-md sm:p-2.5">
      <div className="overflow-hidden rounded-[1.25rem] bg-white text-ink">
        {/* toolbar */}
        <div className="flex flex-wrap items-center gap-3 border-b border-slate-200 p-3 sm:px-5">
          <p className="font-display mr-auto text-lg font-bold text-navy sm:text-xl">
            Tape chart
            <span className="ml-2 font-sans text-sm font-medium text-muted">{DATES[TODAY].toLocaleDateString('en-IN', { month: 'long', year: 'numeric' })}</span>
          </p>
          <label className="flex min-h-11 w-full items-center gap-2 rounded-xl bg-slate-100 px-3 sm:w-52">
            <Search size={16} className="text-muted" aria-hidden />
            <input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Find a guest" aria-label="Find a guest" className="w-full bg-transparent text-base outline-none sm:text-sm" />
            {needle && <span className="whitespace-nowrap text-xs font-semibold text-muted" role="status">{found.length} found</span>}
          </label>
          <LayoutGroup>
            <div role="group" aria-label="Room category" className="flex rounded-xl bg-slate-100 p-1">
              {['All', ...SECTIONS.map(([n]) => n)].map((n) => (
                <button key={n} aria-pressed={cat === n} onClick={() => setCat(n)} className={`relative min-h-9 cursor-pointer rounded-lg px-3 text-sm font-semibold ${cat === n ? 'text-white' : 'text-muted'}`}>
                  {cat === n && <motion.span layoutId="chart-cat" className="absolute inset-0 rounded-lg bg-navy" />}
                  <span className="relative">{n}</span>
                </button>
              ))}
            </div>
          </LayoutGroup>
        </div>

        {/* today at a glance */}
        <ul className="flex flex-wrap gap-x-6 gap-y-1 border-b border-slate-200 px-3 py-2.5 text-sm sm:px-5">
          <li className="font-semibold text-navy">Today</li>
          {counts.map(([l, n, c]) => (
            <li key={l} className="flex items-center gap-2 text-muted">
              <i className={`h-3 w-3 rounded ${c}`} />{l}
              <motion.b key={n} initial={{ scale: 1.5 }} animate={{ scale: 1 }} className="tabular-nums text-ink">{n}</motion.b>
            </li>
          ))}
        </ul>

        <div className="p-2 sm:px-4 sm:py-3">
          <div className={`${cols} gap-x-1 pb-2 text-center`}>
            <span />
            {DATES.map((d, i) => (
              <span key={i} className={`rounded-lg py-1 text-[11px] leading-tight ${i === TODAY ? 'bg-navy text-white' : d.getDay() % 6 === 0 ? 'bg-blush text-red' : 'text-muted'}`}>
                {wd(i)}<b className="block text-sm sm:text-base">{d.getDate()}</b>
              </span>
            ))}
          </div>

          <LayoutGroup>
            {SECTIONS.filter(([n]) => cat === 'All' || cat === n).map(([name, rooms]) => (
              <motion.div layout="position" key={name}>
                <p className="my-1 rounded-md bg-slate-100 px-2 py-1 text-xs font-bold text-navy">{name}</p>
                {rooms.map((room) => (
                  <div key={room} className={`${cols} gap-x-1 py-0.5`}>
                    <span className="font-display self-center text-sm font-bold text-navy sm:text-base">{room}</span>
                    <div className="relative col-span-7 grid h-10 grid-cols-7 sm:h-11">
                      {DATES.map((_, day) => (
                        <button
                          key={day} data-room={room} onClick={() => book(room, day)}
                          disabled={stays.some((s) => covers(s, room, day))}
                          aria-label={`Room ${room}, ${label(day)}, vacant. Book it.`}
                          className={`group mx-0.5 grid cursor-pointer place-items-center rounded-lg ${VACANT} ${day < TODAY ? 'opacity-45' : 'hover:bg-[#cfeadb]'}`}
                        >
                          {day >= TODAY && <Plus size={14} className="text-[#3d7a58] opacity-0 group-hover:opacity-100 group-focus-visible:opacity-100" aria-hidden />}
                        </button>
                      ))}
                      {stays.filter((s) => s.room === room).map((s) => (
                        <motion.button
                          // remounting on a move lets layoutId glide from the drop point into place
                          key={`${s.id}-${s.room}-${s.day}`} layoutId={`stay-${s.id}`}
                          drag dragMomentum={false} dragSnapToOrigin
                          onDragStart={() => setPeek(null)} onDragEnd={(e, info) => drop(s, e, info)}
                          onHoverStart={() => setPeek(s.id)} onHoverEnd={() => setPeek(null)}
                          onFocus={() => setPeek(s.id)} onBlur={() => setPeek(null)}
                          onTap={() => setPicked(s.id)} onKeyDown={(e) => onKey(e, s)}
                          initial={{ scale: .8, opacity: 0 }} animate={{ scale: 1, opacity: needle && !found.includes(s) ? .2 : 1 }}
                          whileHover={{ y: -2 }} whileDrag={{ scale: 1.06, zIndex: 30, boxShadow: '0 18px 30px -10px rgba(16,35,61,.55)' }}
                          transition={{ type: 'spring', stiffness: 420, damping: 34 }}
                          aria-label={`${s.who}, ${ST[s.st][0]}, room ${room}, ${label(s.day)} for ${s.len} nights`}
                          className={`absolute inset-y-0 cursor-grab touch-none truncate rounded-lg px-2 text-left text-[11px] font-semibold active:cursor-grabbing sm:text-[13px] ${ST[s.st][1]} ${picked === s.id ? 'ring-[3px] ring-gold' : ''}`}
                          style={{ left: `calc(${(s.day / 7) * 100}% + 2px)`, width: `calc(${(s.len / 7) * 100}% - 4px)` }}
                        >
                          {s.who}
                          {s.len > 1 && <span className="ml-1 hidden font-normal opacity-80 sm:inline">· {s.len} nights</span>}
                        </motion.button>
                      ))}
                      <AnimatePresence>
                        {stays.filter((s) => s.id === peek && s.room === room).map((s) => (
                          <motion.div
                            key={s.id} aria-hidden initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} transition={{ duration: .15 }}
                            className="pointer-events-none absolute bottom-full z-40 mb-2 w-60 rounded-xl bg-ink p-3 text-left text-xs text-white shadow-[0_18px_34px_-12px_rgba(16,35,61,.6)]"
                            // anchored to the bar's left or right edge, so it never leaves the chart
                            style={s.day < 4 ? { left: `${(s.day / 7) * 100}%` } : { right: `${(Math.max(0, 7 - s.day - s.len) / 7) * 100}%` }}
                          >
                            <p className="font-display text-sm font-bold">{s.who}</p>
                            <p className="mt-1 flex items-center gap-1.5 text-white/80"><i className={`h-2.5 w-2.5 rounded-sm ${ST[s.st][1]}`} />{ST[s.st][0]}</p>
                            <dl className="mt-2 grid grid-cols-[auto_1fr] gap-x-3 gap-y-1 border-t border-white/15 pt-2">
                              {[['Room', `${room}, ${name}`], ['Check-in', onDate(s.day)], ['Checkout', onDate(s.day + s.len)], ['Nights', s.len]].map(([k, v]) => (
                                <Fragment key={k}><dt className="text-white/65">{k}</dt><dd className="text-right font-semibold">{v}</dd></Fragment>
                              ))}
                            </dl>
                          </motion.div>
                        ))}
                      </AnimatePresence>
                    </div>
                  </div>
                ))}
              </motion.div>
            ))}
          </LayoutGroup>
        </div>

        {/* quick peek for the chosen booking, otherwise the hint or the last result */}
        <div className="flex min-h-16 flex-wrap items-center gap-x-4 gap-y-2 border-t border-slate-200 bg-slate-50 px-3 py-2.5 text-sm sm:px-5">
          <AnimatePresence mode="wait">
            <motion.p
              key={msg.text} role="status" initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} transition={{ duration: .15 }}
              className={`mr-auto ${msg.bad ? 'font-semibold text-red' : 'text-muted'}`}
            >{msg.text}</motion.p>
          </AnimatePresence>
          {sel && (
            <motion.div key={sel.id} initial={{ opacity: 0, x: 20 }} animate={{ opacity: 1, x: 0 }} className="flex flex-wrap items-center gap-3">
              <span><b>{sel.who}</b> · Room {sel.room} · {ST[sel.st][0]}</span>
              {sel.st === 'res' && (sel.day <= TODAY
                ? <button onClick={() => setStatus('in', `${sel.who} checked in to room ${sel.room}.`)} className="min-h-10 cursor-pointer rounded-lg bg-[#1f63bd] px-4 font-semibold text-white">Check in</button>
                : <span className="text-muted">Arrives {label(sel.day)}</span>)}
              {sel.st === 'in' && <button onClick={() => setStatus('out', `${sel.who} checked out. The bill is ready.`)} className="min-h-10 cursor-pointer rounded-lg bg-navy px-4 font-semibold text-white">Check out</button>}
              {sel.st === 'res' && (
                <button
                  onClick={() => { setStays(stays.filter((s) => s.id !== sel.id)); say(`Booking cancelled. Room ${sel.room} is free again.`) }}
                  className="min-h-10 cursor-pointer rounded-lg px-3 font-semibold text-red ring-1 ring-red/30"
                >Cancel booking</button>
              )}
              <button onClick={() => setPicked(null)} aria-label="Close booking details" className="grid h-10 w-10 cursor-pointer place-items-center rounded-lg text-muted hover:bg-slate-200"><X size={18} /></button>
            </motion.div>
          )}
        </div>
      </div>
    </div>
  )
}
