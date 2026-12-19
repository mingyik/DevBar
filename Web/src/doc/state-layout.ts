import { escapeXml, measureWithFallback } from "./svg-text";

type Edge = { from: number; to: number; label: string };
type StateGraph = {
  names: string[];
  main: Edge[];
  sides: Lane[];
  loops: Edge[];
};
type Lane = Edge & { side: number };

// Accept only flat diagrams with a single spine. Mermaid has already validated
// the source. Never approximate compound states, styling, directives or notes.
export function stateGraph(source: string): StateGraph | null {
  const lines = source
    .trim()
    .split(/\r?\n/)
    .map((s) => s.trim())
    .filter(Boolean);
  if (!/^stateDiagram(?:-v2)?$/.test(lines.shift() ?? "") || lines.length > 100)
    return null;
  const names: string[] = [];
  const raw = [];
  for (const line of lines) {
    const m =
      /^(\[\*\]|[\p{L}\d_-]+)\s*-->\s*(\[\*\]|[\p{L}\d_-]+)(?:\s*:\s*([^<>;&%]{1,160}))?$/u.exec(
        line,
      );
    if (!m) return null;
    const [, from, to, label = ""] = m;
    for (const id of [from, to])
      if (id !== "[*]" && !names.includes(id)) names.push(id);
    raw.push({ from, to, label });
  }
  if (!names.length || names.length > 40) return null;
  const main: Edge[] = [],
    sides: Lane[] = [],
    loops: Edge[] = [];
  for (const item of raw) {
    const from = item.from === "[*]" ? -1 : names.indexOf(item.from);
    const to = item.to === "[*]" ? names.length : names.indexOf(item.to);
    const edge = { from, to, label: item.label };
    if (to === from + 1 && !main.some((e) => e.from === from)) main.push(edge);
    else if (from < 0 || to === names.length) return null;
    else if (from === to) {
      if (loops.some((e) => e.from === from)) return null;
      loops.push(edge);
    } else {
      const side = to > from + 1 ? 1 : -1;
      const lo = Math.min(from, to),
        hi = Math.max(from, to);
      if (
        sides.some(
          (e) =>
            e.side === side &&
            Math.max(e.from, e.to) >= lo &&
            Math.min(e.from, e.to) <= hi,
        )
      )
        return null;
      sides.push({ ...edge, side });
    }
  }
  if (
    main.filter((e) => e.from >= 0 && e.to < names.length).length !==
    names.length - 1
  )
    return null;
  if (
    loops.some((l) =>
      sides.some((e) => e.side === 1 && (e.from === l.from || e.to === l.from)),
    )
  )
    return null;
  return { names, main, sides, loops };
}

type Colors = { fill: string; line: string; ink: string; label: string };
type Caption = { lines: string[]; w: number; h: number };
function wrap(
  text: string,
  limit: number,
  measure: (t: string) => number,
): Caption {
  const lines: string[] = [];
  let line = "";
  // Keep Latin identifiers together and prefer a break before parentheticals.
  const pieces = text.match(/[（(][^）)]+[）)]|[a-zA-Z0-9._-]+|./gu) ?? [];
  for (const piece of pieces) {
    if (line && measure(line + piece) > limit) {
      lines.push(line.trimEnd());
      line = "";
    }
    line += line ? piece : piece.trimStart();
  }
  if (line) lines.push(line);
  return {
    lines,
    w: lines.length ? Math.ceil(Math.max(...lines.map(measure))) + 12 : 0,
    h: lines.length ? lines.length * 20 + 2 : 0,
  };
}

export function stateLayout(
  graph: StateGraph,
  colors: Colors,
  font: string,
  available: number,
) {
  const { names, main, sides, loops } = graph;
  const measure = (s: string) => measureWithFallback(s, 15, font);
  const compact = available < 440;
  const narrow = available < 360;
  const nodeWidth = Math.ceil(
    Math.max(
      compact ? 98 : 126,
      ...names.map((s) => measureWithFallback(s, 16, font) * 1.1 + 24),
    ),
  );
  const half = nodeWidth / 2;
  const pad = narrow ? 5 : compact ? 8 : 16;
  const labels = new Map<Edge, Caption>();
  for (const e of main)
    labels.set(
      e,
      wrap(
        e.label,
        Math.min(
          available - 20,
          sides.some(
            (s) =>
              Math.min(s.from, s.to) < e.to && Math.max(s.from, s.to) >= e.to,
          ) || loops.some((l) => l.from === e.to)
            ? compact
              ? 112
              : 158
            : 290,
        ),
        measure,
      ),
    );
  for (const e of sides)
    labels.set(e, wrap(e.label, compact ? 84 : 132, measure));
  for (const e of loops)
    labels.set(e, wrap(e.label, narrow ? 60 : compact ? 90 : 140, measure));
  const gap = (i: number) => main.find((e) => e.to === i);
  const distance = (i: number) => {
    const routes = sides.filter((e) => Math.max(e.from, e.to) === i);
    const next = gap(i);
    const height = Math.max(
      0,
      next ? labels.get(next)!.h : 0,
      ...routes.map((e) => labels.get(e)!.h),
    );
    const loop = loops.find((e) => e.from === i);
    return Math.max(
      height + 26,
      loop ? labels.get(loop)!.h + 18 : 0,
      height ? (compact ? 42 : 54) : 26,
    );
  };
  const ys: number[] = [];
  const initialLoop = loops.find((l) => l.from === 0);
  let y = gap(0)
    ? 16 + distance(0)
    : 6 + (initialLoop ? labels.get(initialLoop)!.h : 0);
  for (let i = 0; i < names.length; i++) {
    ys.push(y + 18);
    y += 36;
    if (i + 1 < names.length) y += distance(i + 1);
  }
  const last = gap(names.length);
  const height = y + (last ? distance(names.length) + 22 : 6);
  const laneX = new Map<Edge, number>();
  let left = half + 6,
    right = left;
  for (const e of main) {
    const w = labels.get(e)!.w / 2 + 6;
    left = Math.max(left, w);
    right = Math.max(right, w);
  }
  // Self-loop captions sit above their return line. Reserve the horizontal
  // span of the preceding transition too, so both labels stay clear.
  const loopStart = (e: Edge) => {
    const incoming = gap(e.from);
    return Math.max(half, incoming ? labels.get(incoming)!.w / 2 : 0) + pad;
  };
  for (const e of loops)
    right = Math.max(right, loopStart(e) + Math.max(34, labels.get(e)!.w) + 6);
  for (const e of sides) {
    const cap = labels.get(e)!;
    const end = Math.max(e.from, e.to);
    const middle = gap(end);
    const span = middle ? labels.get(middle)!.w / 2 : 0;
    const through = main.filter(
      (m) => m.to > Math.min(e.from, e.to) && m.to < end,
    );
    const outer = Math.max(
      0,
      ...through.map((m) => labels.get(m)!.w / 2 + pad),
    );
    let offset = Math.max(
      half + 24,
      span + cap.w / 2 + pad,
      outer,
      Math.min(cap.w ? 224 : half + 42, available / 2 - cap.w / 2 - 6),
    );
    if (e.side === 1) {
      for (const l of loops.filter((l) => l.from > e.from && l.from < e.to))
        offset = Math.max(
          offset,
          loopStart(l) + Math.max(34, labels.get(l)!.w) + 8,
        );
    }
    laneX.set(e, e.side * offset);
    const extent = offset + cap.w / 2 + (narrow ? 3 : 6);
    if (e.side === 1) right = Math.max(right, extent);
    else left = Math.max(left, extent);
  }
  if (
    sides.some((e) => e.side === 1) &&
    sides.some((e) => e.side === -1) &&
    !compact
  )
    left = right = Math.max(left, right);
  const width = Math.ceil(left + right);
  const cx = left;
  const paths: string[] = [],
    nodes: string[] = [],
    texts: string[] = [];
  const ink = escapeXml(colors.ink),
    line = escapeXml(colors.line),
    fill = escapeXml(colors.fill);
  function caption(e: Edge, x: number, y: number) {
    const { w, h, lines } = labels.get(e)!;
    if (!lines.length) return;
    texts.push(
      `<rect x="${x - w / 2}" y="${y - h / 2}" width="${w}" height="${h}" rx="3" fill="${escapeXml(colors.label)}" fill-opacity="0.5"/>`,
    );
    lines.forEach((s, i) =>
      texts.push(
        `<text x="${x}" y="${y + (i - (lines.length - 1) / 2) * 20 + 5}" fill="${ink}">${escapeXml(s)}</text>`,
      ),
    );
  }
  function arrow(d: string, x: number, y: number, angle: number) {
    paths.push(
      `<path d="${d}" stroke="${line}" fill="none" stroke-width="1.45" stroke-linejoin="round"/><path transform="translate(${x} ${y}) rotate(${angle})" d="M0 0L-8 -4V4Z" fill="${line}"/>`,
    );
  }
  names.forEach((name, i) => {
    nodes.push(
      `<rect x="${cx - half}" y="${ys[i] - 18}" width="${nodeWidth}" height="36" rx="7" stroke="${line}" stroke-opacity=".46" stroke-width="1.3" fill="${fill}"/><text x="${cx}" y="${ys[i] + 5}" fill="${ink}" font-size="16" font-weight="600">${escapeXml(name)}</text>`,
    );
  });
  for (const e of main) {
    const a = e.from < 0 ? 16 : ys[e.from] + 18;
    const b = e.to === names.length ? height - 20 : ys[e.to] - 18;
    const mid = (a + b) / 2 - 2,
      h = labels.get(e)!.h / 2;
    arrow(`M${cx} ${a}V${mid - h}M${cx} ${mid + h}V${b - 3}`, cx, b, 90);
    caption(e, cx, mid);
    if (e.from < 0)
      nodes.push(`<circle cx="${cx}" cy="10" r="6" fill="${ink}"/>`);
    if (e.to === names.length)
      nodes.push(
        `<circle cx="${cx}" cy="${height - 12}" r="8" fill="none" stroke="${ink}" stroke-width="1.6"/><circle cx="${cx}" cy="${height - 12}" r="4.7" fill="${ink}"/>`,
      );
  }
  for (const e of sides) {
    const x = cx + laneX.get(e)!,
      a = ys[e.from],
      b = ys[e.to],
      s = e.side,
      sign = Math.sign(b - a);
    const end = Math.max(e.from, e.to);
    const middle = (ys[end] + ys[end - 1]) / 2 - 2;
    const h = labels.get(e)!.h / 2;
    const port = cx + s * half;
    arrow(
      `M${port} ${a}H${x - s * 8}Q${x} ${a} ${x} ${a + sign * 8}V${middle - sign * h}M${x} ${middle + sign * h}V${b - sign * 8}Q${x} ${b} ${x - s * 8} ${b}H${port + 3 * s}`,
      port,
      b,
      s === 1 ? 180 : 0,
    );
    caption(e, x, middle);
  }
  for (const e of loops) {
    const box = labels.get(e)!,
      x = cx + half,
      y = ys[e.from],
      w = Math.max(34, box.w);
    const edge = cx + loopStart(e) + w;
    arrow(
      `M${x} ${y - 11}H${edge - 7}Q${edge} ${y - 11} ${edge} ${y - 4}V${y + 4}Q${edge} ${y + 11} ${edge - 7} ${y + 11}H${x + 3}`,
      x,
      y + 11,
      180,
    );
    caption(e, edge - w / 2, y - 17 - box.h / 2);
  }
  return {
    width,
    height,
    content: `<g font-family="${escapeXml(font)}" font-size="15" text-anchor="middle"><g opacity=".76">${paths.join("")}</g>${nodes.join("")}${texts.join("")}</g>`,
  };
}
