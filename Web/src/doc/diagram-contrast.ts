type Color = { r: number; g: number; b: number; a: number };
const unit = (value: number) => Math.min(1, Math.max(0, value));

function fromHsl(h: number, s: number, l: number, a = 1): Color {
  const component = (n: number) => {
    const k = (n + (((h % 360) + 360) % 360) / 30) % 12;
    return Math.round(
      255 *
        (l - s * Math.min(l, 1 - l) * Math.max(-1, Math.min(k - 3, 9 - k, 1))),
    );
  };
  return { r: component(0), g: component(8), b: component(4), a };
}

export function parseColor(value: string): Color | undefined {
  const text = value.trim().toLowerCase();
  if (/^#(?:[\da-f]{3,4}|[\da-f]{6}|[\da-f]{8})$/.test(text)) {
    const digits =
      text.length <= 5 ? text.slice(1).replace(/./g, "$&$&") : text.slice(1);
    const byte = (i: number) => parseInt(digits.slice(i, i + 2), 16);
    return {
      r: byte(0),
      g: byte(2),
      b: byte(4),
      a: digits.length === 8 ? byte(6) / 255 : 1,
    };
  }
  const match = /^(rgb|hsl)a?\(([^()]+)\)$/.exec(text);
  if (!match) return;
  const parts = match[2].trim().split(/\s*[,/]\s*|\s+/);
  if (
    parts.length < 3 ||
    parts.length > 4 ||
    !parts.every((p) => /^[+-]?(?:\d+\.?\d*|\.\d+)%?$/.test(p))
  )
    return;
  const channel = (p: string, max: number) =>
    unit(parseFloat(p) / (p.endsWith("%") ? 100 : max));
  const a = parts[3] ? channel(parts[3], 1) : 1;
  if (match[1] === "hsl")
    return fromHsl(
      parseFloat(parts[0]),
      channel(parts[1], 1),
      channel(parts[2], 1),
      a,
    );
  const [r, g, b] = parts.map((p) => 255 * channel(p, 255));
  return { r, g, b, a };
}

function luminance({ r, g, b }: Color) {
  function linear(c: number) {
    const v = c / 255;
    return v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
  }
  return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b);
}
export function contrast(a: Color, b: Color) {
  const x = luminance(a),
    y = luminance(b);
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05);
}
export function composite(front: Color, back: Color, opacity = 1): Color {
  const t = front.a * unit(opacity);
  const mix = (x: number, y: number) => x * t + y * (1 - t);
  return {
    r: mix(front.r, back.r),
    g: mix(front.g, back.g),
    b: mix(front.b, back.b),
    a: 1,
  };
}
function css({ r, g, b, a }: Color) {
  return `rgba(${r},${g},${b},${a})`; // devbar:allow-color
}

function toHsl(fill: Color) {
  const { r, g, b } = fill;
  const hi = Math.max(r, g, b),
    lo = Math.min(r, g, b),
    delta = hi - lo;
  const hue =
    delta === 0
      ? 0
      : 60 *
        (hi === r
          ? (g - b) / delta
          : hi === g
            ? 2 + (b - r) / delta
            : 4 + (r - g) / delta);
  const saturation = delta === 0 ? 0 : delta / Math.min(hi + lo, 510 - hi - lo);
  return { hue, saturation, lightness: (hi + lo) / 510 };
}

export function partitionPaint(
  fill: Color,
  base: Color,
  ink: Color,
  opacity: number,
  note?: { fill: Color; ink: Color; opacity: number },
) {
  function readable(color: Color) {
    const background = composite(color, base, opacity);
    return (
      contrast(ink, background) >= 4.5 &&
      (!note ||
        contrast(note.ink, composite(note.fill, background, note.opacity)) >=
          4.5)
    );
  }
  if (readable(fill)) return;
  const { hue, saturation: original } = toHsl(fill);
  const saturation = Math.min(0.23, original);
  const a = fill.a;
  const lightInk = luminance(ink) > 0.179;
  for (let offset = 0; offset <= 21; offset++) {
    const step = lightInk ? 21 - offset : 79 + offset;
    const color = fromHsl(hue, saturation, step / 100, a);
    if (readable(color))
      return {
        fill: css(color),
        stroke: css(fromHsl(hue, saturation, 0.49, a)),
      };
  }
}

// Change only the ink when a fill encodes meaning (task status, branch, etc.).
export function readableInk(
  ink: Color,
  background: Color,
  minimum: 3 | 4.5 = 4.5,
) {
  if (!ink.a || contrast(composite(ink, background), background) >= minimum)
    return;
  const { hue, saturation, lightness } = toHsl(ink);
  const towardsLight = luminance(background) < 0.179;
  const end = towardsLight ? 1 : 0;
  let low = lightness,
    high = end;
  for (let i = 0; i < 8; i++) {
    const mid = (low + high) / 2;
    const candidate = fromHsl(hue, saturation, mid);
    if (contrast(candidate, background) >= minimum + 0.5) high = mid;
    else low = mid;
  }
  return css(fromHsl(hue, saturation, high));
}
