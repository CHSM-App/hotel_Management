// Marathi and Hindi in a jsPDF document. Its built-in Helvetica has no
// Devanagari (the names come out as random letters), and embedding a font would
// not be enough: jsPDF does not shape the script, so matras and joined letters
// would land in the wrong order. The browser does shape it, so such text is
// drawn on a canvas and placed in the page as a picture. Everything Helvetica
// can write is left to jsPDF untouched.

// Latin-1, plus the WinAnsi punctuation Helvetica also has.
// eslint-disable-next-line no-control-regex
const NOT_IN_HELVETICA = /[^\u0000-ÿ–—‘’“”•…€]/;

export const needsPicture = (value) => NOT_IN_HELVETICA.test(String(value));

const SCALE = 5; // canvas pixels per point: 360 dpi

// Call once on a new document made with unit: 'pt'.
export function withUnicodeText(pdf) {
  const writeText = pdf.text.bind(pdf);
  const textWidth = pdf.getTextWidth.bind(pdf);
  let context;

  // A canvas set to the document's current size and weight.
  const prepare = (canvas) => {
    const ctx = canvas.getContext('2d');
    const weight = pdf.getFont().fontStyle.includes('bold') ? 700 : 400;
    ctx.font = `${weight} ${pdf.getFontSize() * SCALE}px "Noto Sans Devanagari", "Nirmala UI", Mangal, Helvetica, Arial, sans-serif`;
    return ctx;
  };
  const measure = (value) => {
    context ||= document.createElement('canvas');
    return prepare(context).measureText(value).width / SCALE;
  };

  const drawLine = (value, x, y, options) => {
    const size = pdf.getFontSize();
    const width = measure(value);
    const canvas = document.createElement('canvas');
    canvas.width = Math.ceil(width * SCALE) || 1;
    canvas.height = Math.ceil(size * 1.5 * SCALE);
    const ctx = prepare(canvas); // after sizing, which resets the canvas
    ctx.fillStyle = pdf.getTextColor();
    ctx.fillText(value, 0, size * 1.1 * SCALE);
    const shown = options?.maxWidth ? Math.min(width, options.maxWidth) : width;
    const shift = options?.align === 'right' ? shown : options?.align === 'center' ? shown / 2 : 0;
    // jsPDF's y is the text baseline.
    pdf.addImage(canvas.toDataURL('image/png'), 'PNG', x - shift, y - size * 1.1, shown, size * 1.5, undefined, 'FAST');
  };

  pdf.getTextWidth = (value) => (needsPicture(value) ? measure(String(value)) : textWidth(value));

  const splitText = pdf.splitTextToSize.bind(pdf);
  pdf.splitTextToSize = (text, width, options) => {
    if (!needsPicture(text)) return splitText(text, width, options);
    const lines = [];
    for (const word of String(text).split(/\s+/)) {
      const joined = lines.length ? `${lines.at(-1)} ${word}` : word;
      if (lines.length && measure(joined) <= width) lines[lines.length - 1] = joined;
      else lines.push(word);
    }
    return lines;
  };

  pdf.text = (text, x, y, options, ...rest) => {
    const lines = Array.isArray(text) ? text : [text];
    if (!lines.some(needsPicture)) return writeText(text, x, y, options, ...rest);
    lines.forEach((line, i) => drawLine(String(line), x, y + i * pdf.getFontSize() * pdf.getLineHeightFactor(), options));
    return pdf;
  };

  return pdf;
}
