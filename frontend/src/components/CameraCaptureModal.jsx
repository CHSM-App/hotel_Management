import { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { canvasToJpeg, stitchImages } from '../lib/stitchImages';

const LAST_CAM_KEY = 'idCaptureCameraId';

const solid = { height: 40, padding: '0 18px', border: 0, borderRadius: 8, cursor: 'pointer', fontWeight: 600, color: '#fff' };

function cameraError(err) {
  if (!window.isSecureContext || !navigator.mediaDevices?.getUserMedia) {
    return 'The camera only works on a secure (https) page. Open the app over https or on localhost.';
  }
  if (err?.name === 'NotAllowedError') return 'Camera access was blocked. Allow it in the browser address bar and try again.';
  if (err?.name === 'NotFoundError') return 'No camera found. Plug in a webcam and try again.';
  if (err?.name === 'NotReadableError') return 'The camera is in use by another app. Close it and try again.';
  return 'Could not start the camera.';
}

// Live webcam preview in a dialog. Single mode shoots the front, then offers
// "Add back side" (stitched into one image) or Done. `multiple` keeps the dialog
// open so several cards can be shot for the AI scan, then Done.
export default function CameraCaptureModal({ multiple = false, title = 'Capture ID', onCapture, onClose }) {
  const videoRef = useRef(null);
  const streamRef = useRef(null);
  const [devices, setDevices] = useState([]);
  const [deviceId, setDeviceId] = useState(() => localStorage.getItem(LAST_CAM_KEY) || '');
  const [error, setError] = useState('');
  const [activeId, setActiveId] = useState('');
  const [ready, setReady] = useState(false);
  const [shots, setShots] = useState([]);

  useEffect(() => {
    let cancelled = false;
    const stop = () => streamRef.current?.getTracks().forEach((t) => t.stop());
    (async () => {
      try {
        if (!window.isSecureContext || !navigator.mediaDevices?.getUserMedia) throw new Error('insecure');
        stop();
        const video = { width: { ideal: 1920 }, height: { ideal: 1080 } };
        if (deviceId) video.deviceId = { exact: deviceId };
        let stream;
        try {
          stream = await navigator.mediaDevices.getUserMedia({ video });
        } catch (e) {
          // A remembered camera that was unplugged: fall back to the default one.
          if (deviceId && e?.name === 'OverconstrainedError') {
            localStorage.removeItem(LAST_CAM_KEY);
            setDeviceId('');
            return;
          }
          throw e;
        }
        if (cancelled) {
          stream.getTracks().forEach((t) => t.stop());
          return;
        }
        streamRef.current = stream;
        if (videoRef.current) videoRef.current.srcObject = stream;
        // Labels are only readable once permission is granted.
        const all = await navigator.mediaDevices.enumerateDevices();
        if (cancelled) return;
        setDevices(all.filter((d) => d.kind === 'videoinput'));
        setActiveId(stream.getVideoTracks()[0]?.getSettings().deviceId || '');
        setReady(true);
      } catch (err) {
        if (!cancelled) setError(cameraError(err));
      }
    })();
    return () => {
      cancelled = true;
      stop();
    };
  }, [deviceId]);


  const capture = async () => {
    const v = videoRef.current;
    if (!v || !v.videoWidth) return;
    const canvas = document.createElement('canvas');
    canvas.width = v.videoWidth;
    canvas.height = v.videoHeight;
    canvas.getContext('2d').drawImage(v, 0, 0);
    const blob = await canvasToJpeg(canvas);
    if (!blob) {
      setError('Could not capture the photo. Try again.');
      return;
    }
    const file = new File([blob], `id-${Date.now()}.jpg`, { type: 'image/jpeg' });
    if (multiple || shots.length === 0) {
      setShots((s) => [...s, { file, url: URL.createObjectURL(file) }]);
    } else {
      // Back side: join with the front into the one document.
      onCapture([await stitchImages([shots[0].file, file])]);
    }
  };

  // Free the thumbnails' object URLs on the way out.
  const shotsRef = useRef(shots);
  useEffect(() => {
    shotsRef.current = shots;
  }, [shots]);
  useEffect(() => () => shotsRef.current.forEach((s) => URL.revokeObjectURL(s.url)), []);

  // Portalled to <body>: rendered inside a form field it was squeezed into that
  // field's narrow column instead of centring over the page.
  return createPortal(
    // .glass-backdrop is only the scrim colour; the overlay positioning comes
    // from each page's own class, so it is set here (above the booking form's 100).
    <div
      className="glass-backdrop"
      style={{ position: 'fixed', inset: 0, zIndex: 1000, display: 'flex', alignItems: 'center', justifyContent: 'center', padding: 20 }}
      onClick={onClose}
    >
      <div
        className="glass-panel"
        role="dialog"
        aria-label={title}
        style={{ width: '100%', maxWidth: 960, height: '90vh', display: 'flex', flexDirection: 'column', padding: 20 }}
        onClick={(e) => e.stopPropagation()}
      >
        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 12 }}>
          <h3 style={{ margin: 0 }}>{title}</h3>
          <button type="button" className="modal-form__close" onClick={onClose} aria-label="Close" title="Close">×</button>
        </div>

        {error ? (
          <div className="form-banner form-banner--error" role="alert">{error}</div>
        ) : (
          <>
            {devices.length > 1 && (
              <div className="field" style={{ marginBottom: 10 }}>
                <label htmlFor="idCaptureCamera">Camera</label>
                <select
                  id="idCaptureCamera"
                  value={activeId}
                  onChange={(e) => {
                    setReady(false);
                    setError('');
                    localStorage.setItem(LAST_CAM_KEY, e.target.value);
                    setDeviceId(e.target.value);
                  }}
                >
                  {devices.map((d, i) => (
                    <option key={d.deviceId} value={d.deviceId}>{d.label || `Camera ${i + 1}`}</option>
                  ))}
                </select>
              </div>
            )}
            <video
              ref={videoRef}
              autoPlay
              playsInline
              muted
              style={{ width: '100%', flex: 1, minHeight: 0, background: '#000', borderRadius: 8, objectFit: 'contain' }}
            />
            <p className="bookings-panel__hint">
              {!multiple && shots.length === 1
                ? 'Front captured. Turn the card over and capture the back, or press Done.'
                : 'Hold the card flat, fill the frame, avoid glare.'}
            </p>
            {shots.length > 0 && (
              <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', margin: '8px 0' }}>
                {shots.map((s, i) => (
                  <span key={s.url} style={{ position: 'relative' }}>
                    <img src={s.url} alt={`Photo ${i + 1}`} style={{ height: 56, borderRadius: 4 }} />
                    <button
                      type="button"
                      aria-label={`Remove photo ${i + 1}`}
                      onClick={() => {
                        URL.revokeObjectURL(s.url);
                        setShots((all) => all.filter((x) => x !== s));
                      }}
                      style={{ position: 'absolute', top: -6, right: -6, borderRadius: '50%', border: 0, width: 18, height: 18, cursor: 'pointer', lineHeight: '18px', padding: 0 }}
                    >×</button>
                  </span>
                ))}
              </div>
            )}
          </>
        )}

        <div style={{ display: 'flex', gap: 10, justifyContent: 'flex-end', marginTop: 12 }}>
          <button type="button" className="btn-secondary" onClick={onClose}>Cancel</button>
          {!error && (
            <button type="button" style={{ ...solid, background: '#16a34a', opacity: ready ? 1 : 0.5 }} onClick={capture} disabled={!ready}>
              {multiple && shots.length ? 'Capture another' : shots.length ? 'Capture back side' : 'Capture'}
            </button>
          )}
          {shots.length > 0 && (
            <button type="button" style={{ ...solid, background: '#2563eb' }} onClick={() => onCapture(shots.map((s) => s.file))}>
              {multiple ? `Done (${shots.length})` : 'Done (front only)'}
            </button>
          )}
        </div>
      </div>
    </div>,
    document.body
  );
}
