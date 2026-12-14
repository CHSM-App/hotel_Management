import { useEffect, useRef } from 'react';
import { createPortal } from 'react-dom';

// A File shown from memory. The object URL is set on the element and revoked with it.
export function FileView({ file, ...props }) {
  const ref = useRef(null);
  useEffect(() => {
    const url = URL.createObjectURL(file);
    ref.current.src = url;
    return () => URL.revokeObjectURL(url);
  }, [file]);
  return file.type === 'application/pdf' ? <iframe ref={ref} title={file.name} {...props} /> : <img ref={ref} alt={file.name} {...props} />;
}

// The picture, large, in a pop-up. `onRemove` adds a Remove button.
export default function FilePreview({ file, onClose, onRemove }) {
  return createPortal(
    <div
      className="glass-backdrop"
      style={{ position: 'fixed', inset: 0, zIndex: 1100, display: 'flex', alignItems: 'center', justifyContent: 'center', padding: 20 }}
      // Stopped: React bubbles a portal's clicks to the form and modal behind it.
      onClick={(e) => {
        e.stopPropagation();
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div className="glass-panel" role="dialog" aria-label="ID photo" style={{ width: '100%', maxWidth: 900, height: '90vh', display: 'flex', flexDirection: 'column', gap: 12, padding: 20 }}>
        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
          <h3 style={{ margin: 0 }}>ID photo</h3>
          <button type="button" className="modal-form__close" onClick={onClose} aria-label="Close" title="Close">×</button>
        </div>
        <FileView file={file} style={{ width: '100%', flex: 1, minHeight: 0, objectFit: 'contain', border: 0 }} />
        {onRemove && (
          <button type="button" className="btn-secondary" style={{ alignSelf: 'flex-end' }} onClick={onRemove}>Remove photo</button>
        )}
      </div>
    </div>,
    document.body
  );
}
