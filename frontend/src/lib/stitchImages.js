// Front + back of an ID card -> one tall JPEG, so the single ID-document slot
// keeps both sides. One file in comes back untouched (PDFs included).
const MAX_BYTES = 5 * 1024 * 1024; // the server's ID upload limit
const MAX_WIDTH = 1600;
const GAP = 12;

// Lower the quality until the JPEG fits the upload limit.
export function canvasToJpeg(canvas) {
  const attempt = (q) =>
    new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', q)).then((blob) =>
      blob && blob.size > MAX_BYTES && q > 0.4 ? attempt(q - 0.2) : blob
    );
  return attempt(0.9);
}

export async function stitchImages(files) {
  const list = files.filter(Boolean).slice(0, 2);
  if (list.length < 2 || list.some((f) => !f.type.startsWith('image/'))) return list[0] ?? null;

  const bitmaps = await Promise.all(list.map((f) => createImageBitmap(f)));
  const width = Math.min(MAX_WIDTH, Math.max(...bitmaps.map((b) => b.width)));
  const heights = bitmaps.map((b) => Math.round((b.height * width) / b.width));

  const canvas = document.createElement('canvas');
  canvas.width = width;
  canvas.height = heights.reduce((a, b) => a + b, 0) + GAP * (bitmaps.length - 1);
  const ctx = canvas.getContext('2d');
  ctx.fillStyle = '#fff';
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  let y = 0;
  bitmaps.forEach((b, i) => {
    ctx.drawImage(b, 0, y, width, heights[i]);
    y += heights[i] + GAP;
    b.close?.();
  });

  const blob = await canvasToJpeg(canvas);
  if (!blob) return list[0];
  return new File([blob], `id-${Date.now()}.jpg`, { type: 'image/jpeg' });
}
