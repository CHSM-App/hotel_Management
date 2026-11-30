import { useCallback, useEffect, useState } from 'react';

// The rendered height of a document node, kept current for as long as the
// node exists.
//
// Watched rather than measured once. The thumbnails stretch the memo's open
// stay block by exactly the slack between the bill's natural height and the
// sheet, so the figure has to be right *and* current: read a moment too early
// (before the webfonts settle, on the first paint) or left stale (the language
// toggle re-wraps every line; the draft re-prices as the form changes) and the
// stretched bill overshoots the sheet by the difference — which the sheet then
// clips, taking the signature row and the thank-you off the bottom. An
// observer reports every one of those changes; a one-shot effect keyed on the
// props it happened to know about missed all of them.
//
// Returns a callback ref, because the node it watches is mounted and unmounted
// with the fold it lives in — and the node itself, for the caller that needs
// to hand the same copy to the PDF capture.
//
// The observer fires its first report on observe(), so nothing is read
// synchronously here; a browser without it reads once, a frame after mount.
export default function useMeasuredHeight() {
  const [node, setNode] = useState(null);
  const [height, setHeight] = useState(0);
  const attach = useCallback((el) => setNode(el), []);

  useEffect(() => {
    if (!node) return undefined;
    if (typeof ResizeObserver === 'undefined') {
      const frame = requestAnimationFrame(() => setHeight(node.offsetHeight));
      return () => cancelAnimationFrame(frame);
    }
    const observer = new ResizeObserver(() => setHeight(node.offsetHeight));
    observer.observe(node);
    return () => observer.disconnect();
  }, [node]);

  return [attach, height, node];
}
