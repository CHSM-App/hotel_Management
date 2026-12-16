import { useEffect, useRef, useState } from 'react';
import CameraCaptureModal from './CameraCaptureModal';
import FilePreview, { FileView } from './FilePreview';
import { stitchImages } from '../lib/stitchImages';

// Drop-in for the ID document <input type="file">: pick from the device, or
// take the photo with the laptop / external webcam. `onChange(File | null)`.
// Same height as the text inputs beside it so the row stays level.
const btn = { height: 'var(--ctl-h, 44px)', minHeight: 0, width: 'var(--ctl-h, 44px)', padding: 0, display: 'grid', placeItems: 'center', minWidth: 0 };
const icon = { width: 22, height: 22, fill: 'none', stroke: 'currentColor', strokeWidth: 2, strokeLinecap: 'round', strokeLinejoin: 'round' };

// Opens leftwards from the button: the Document field sits at the right edge of
// its row, so a menu hung off its left would run out of the form.
const menuBox = {
  position: 'absolute', top: 'calc(100% + 4px)', right: 0, zIndex: 30, minWidth: 150,
  background: '#fff', border: '1px solid #d6dbe4', borderRadius: 8, padding: 4,
  boxShadow: '0 6px 18px rgba(15,23,42,0.16)', display: 'grid', gap: 2,
};
const menuItem = {
  display: 'flex', alignItems: 'center', gap: 8, padding: '9px 10px', border: 0, borderRadius: 6,
  background: 'transparent', color: '#0f172a', font: 'inherit', fontSize: 13.5, fontWeight: 600,
  cursor: 'pointer', textAlign: 'left', whiteSpace: 'nowrap',
};

export default function IdDocumentInput({ id, accept, file, onChange }) {
  const fileRef = useRef(null);
  const [camera, setCamera] = useState(false);
  const [viewing, setViewing] = useState(false);
  const [menu, setMenu] = useState(false);
  const wrap = useRef(null);

  // Closes on a click anywhere else, or Escape.
  useEffect(() => {
    if (!menu) return undefined;
    const away = (e) => {
      if (!wrap.current?.contains(e.target)) setMenu(false);
    };
    const esc = (e) => e.key === 'Escape' && setMenu(false);
    document.addEventListener('mousedown', away);
    document.addEventListener('keydown', esc);
    return () => {
      document.removeEventListener('mousedown', away);
      document.removeEventListener('keydown', esc);
    };
  }, [menu]);
  const pick = onChange;

  return (
    <>
      {/* One button. With no document it opens a small menu (camera or device);
          with one it opens the preview, where the document can be removed. */}
      <div ref={wrap} style={{ position: 'relative', width: 'var(--ctl-h, 44px)' }}>
        {file ? (
          <button
            type="button"
            className="btn-secondary"
            id={id}
            style={{ ...btn, overflow: 'hidden', border: '2px solid #2563eb' }}
            aria-label="View ID photo"
            title="View ID photo"
            onClick={() => setViewing(true)}
          >
            {file.type === 'application/pdf' ? 'PDF' : <FileView file={file} style={{ width: '100%', height: '100%', objectFit: 'cover' }} />}
          </button>
        ) : (
          <button
            type="button"
            className="btn-secondary"
            id={id}
            style={{ ...btn, color: '#2563eb', background: '#e8f0fe' }}
            aria-label="Add ID document"
            aria-haspopup="menu"
            aria-expanded={menu}
            title="Add ID document"
            onClick={() => setMenu((m) => !m)}
          >
            <svg viewBox="0 0 24 24" style={icon} aria-hidden="true">
              <path d="M21 11l-8.5 8.5a5 5 0 0 1-7-7L14 4a3.5 3.5 0 0 1 5 5l-8.5 8.5a2 2 0 0 1-3-3L15 7" />
            </svg>
          </button>
        )}
        {menu && (
          <div role="menu" style={menuBox}>
            <button
              type="button"
              role="menuitem"
              style={menuItem}
              onClick={() => {
                setMenu(false);
                setCamera(true);
              }}
            >
              <svg viewBox="0 0 24 24" style={{ ...icon, width: 18, height: 18 }} aria-hidden="true">
                <path d="M4 8h3l2-3h6l2 3h3v11H4z" />
                <circle cx="12" cy="13" r="3.5" />
              </svg>
              Take photo
            </button>
            <button
              type="button"
              role="menuitem"
              style={menuItem}
              onClick={() => {
                setMenu(false);
                fileRef.current?.click();
              }}
            >
              <svg viewBox="0 0 24 24" style={{ ...icon, width: 18, height: 18 }} aria-hidden="true">
                <path d="M12 16V4M7 9l5-5 5 5M5 20h14" />
              </svg>
              From device
            </button>
          </div>
        )}
        <input
          ref={fileRef}
          type="file"
          accept={accept}
          multiple
          hidden
          onChange={async (e) => {
            // Two images = front and back: join them into the one document.
            const files = [...e.target.files];
            e.target.value = '';
            pick(files.length > 1 ? await stitchImages(files) : files[0] || null);
          }}
        />
      </div>
      {viewing && file && (
        <FilePreview
          file={file}
          onClose={() => setViewing(false)}
          onRemove={() => {
            setViewing(false);
            pick(null);
          }}
        />
      )}
      {camera && (
        <CameraCaptureModal
          title="Capture ID document"
          onClose={() => setCamera(false)}
          onCapture={([file]) => {
            setCamera(false);
            pick(file);
          }}
        />
      )}
    </>
  );
}
