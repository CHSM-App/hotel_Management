// "Ledgers & accounts": the standalone double-entry books (public/ledgers.html),
// shown inside the dashboard; the sidebar picks the view. The page has no login
// of its own; it reaches the API through window.__ledgerApi (this session's token).
import { lazy, Suspense, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { apiDelete, apiGet, apiGetBlob, apiPost, apiPostForm, apiPut } from '../../lib/api';
import { getSession } from '../../lib/auth';

// The pop-up and the advance-receipt view, loaded only when a bill is opened.
const LedgerBillModal = lazy(() => import('./LedgerBillModal'));
const LedgerReceiptView = lazy(() => import('./LedgerReceiptView'));

// Set before the iframe mounts, so the page finds it on load.
const opt = () => ({ token: getSession()?.token });
window.__ledgerApi = {
  get: (p) => apiGet(p, opt()),
  post: (p, b) => apiPost(p, b, opt()),
  put: (p, b) => apiPut(p, b, opt()),
  del: (p) => apiDelete(p, opt()),
  postForm: (p, f) => apiPostForm(p, f, opt()),
  blob: (p) => apiGetBlob(p, opt()),
};

export default function LedgersFrame({ view }) {
  const ref = useRef(null);
  const first = useRef(view);
  // The shell is a sticky top bar + a page area; size the frame to exactly the space
  // under the bar (same formula as the sidebar) and cancel .dash-main's top/bottom
  // padding, so the header meets the bar and Grand total sits on the screen edge.
  // Sides stay inside the padding: a wider frame made the whole page scroll sideways.
  const [m, setM] = useState('0');
  useLayoutEffect(() => {
    const pcs = getComputedStyle(ref.current.parentElement);
    setM(`${-(parseFloat(pcs.paddingTop) || 0)}px 0 ${-(parseFloat(pcs.paddingBottom) || 0)}px`);
  }, []);

  // While a drawer/dialog is open inside the frame, dim the rest of the dashboard too
  // (sidebar, top bar): a box the size of the frame whose shadow spreads over the page.
  const [dim, setDim] = useState(null);
  const [over, setOver] = useState(null); // an advance receipt opened on top of the pop-up
  const [open, setOpen] = useState(null); // { modal } the bill pop-up
  useEffect(() => {
    const on = (e) => {
      if (e.source !== ref.current?.contentWindow) return;
      const d = e.data || {};
      if ('ledgerModal' in d) setDim(d.ledgerModal ? ref.current.getBoundingClientRect() : null);
      if (d.ledgerOpen) {
        const o = d.ledgerOpen;
        ref.current.contentWindow.postMessage({ ledgerClose: 1 }, '*'); // drawer steps aside
        setOver(null);
        setOpen({ modal: o });
      }
    };
    window.addEventListener('message', on);
    return () => window.removeEventListener('message', on);
  }, []);

  // Later sidebar clicks change the page's hash; its hashchange handler re-renders.
  useEffect(() => {
    const w = ref.current?.contentWindow;
    if (w && w.location.hash !== `#${view}` && w.document.readyState === 'complete') w.location.hash = view;
  }, [view]);

  return (
    <>
    {dim && (
      <div
        aria-hidden="true"
        style={{ position: 'fixed', left: dim.left, top: dim.top, width: dim.width, height: dim.height, boxShadow: '0 0 0 100vmax rgba(10,11,12,.55)', pointerEvents: 'none', zIndex: 2147483000 }}
      />
    )}
    <iframe
      ref={ref}
      title="Ledgers & accounts"
      src={`${import.meta.env.BASE_URL}ledgers.html#${first.current}`}
      style={{ width: '100%', height: 'calc(100svh - var(--dash-topbar-h, 58px))', margin: m, display: 'block', border: 0 }}
    />
    <Suspense fallback={null}>
      {/* The pop-up stays mounted (hidden) under a receipt, so closing that returns to
          the same tab, not to the register. */}
      {open?.modal && (
        <LedgerBillModal
          data={open.modal}
          tab={open.modal.mode === 'bill' ? 'bill' : 'details'}
          hidden={Boolean(over)}
          onOpenReceipt={(id) => setOver({ receipt: id })}
          onClose={() => { setOver(null); setOpen(null); }}
        />
      )}
      {over?.receipt && <LedgerReceiptView id={over.receipt} onClose={() => setOver(null)} />}
    </Suspense>
    </>
  );
}
