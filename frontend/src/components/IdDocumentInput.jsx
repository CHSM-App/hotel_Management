import { useRef, useState } from 'react';
import CameraCaptureModal from './CameraCaptureModal';
import { stitchImages } from '../lib/stitchImages';

// Drop-in for the ID document <input type="file">: pick from the device, or
// take the photo with the laptop / external webcam. `onChange(File | null)`.
// Same height as the text inputs beside it so the row stays level.
const btn = { height: 44, width: 44, padding: 0, display: 'grid', placeItems: 'center', minWidth: 0 };
const icon = { width: 22, height: 22, fill: 'none', stroke: 'currentColor', strokeWidth: 2, strokeLinecap: 'round', strokeLinejoin: 'round' };

export default function IdDocumentInput({ id, accept, file, onChange }) {
  const fileRef = useRef(null);
  const [camera, setCamera] = useState(false);
  const pick = onChange;

  return (
    <>
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(2, 44px)', gap: 8 }}>
        <button
          type="button"
          className="btn-secondary"
          id={id}
          style={{ ...btn, color: '#2563eb', background: '#e8f0fe' }}
          aria-label="Choose file from device"
          title={file ? `Selected: ${file.name}. Click to replace from device` : 'Choose a file from this device (select 2 images for front and back)'}
          onClick={() => fileRef.current?.click()}
        >
          <svg viewBox="0 0 24 24" style={icon} aria-hidden="true">
            <path d="M12 16V4M7 9l5-5 5 5M5 20h14" />
          </svg>
        </button>
        <button
          type="button"
          className="btn-secondary"
          style={{ ...btn, color: '#fff', background: '#16a34a' }}
          aria-label="Take photo with camera"
          title="Take a photo with the webcam"
          onClick={() => setCamera(true)}
        >
          <svg viewBox="0 0 24 24" style={icon} aria-hidden="true">
            <path d="M4 8h3l2-3h6l2 3h3v11H4z" />
            <circle cx="12" cy="13" r="3.5" />
          </svg>
        </button>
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
