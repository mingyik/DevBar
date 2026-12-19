import { compactBounds, compactOptions } from "./compact-chart";
import { timelineLayout } from "./timeline-layout";
import { measureWithFallback } from "./svg-text";
import { stateGraph, stateLayout } from "./state-layout";

type Fit = (available: number) => number;
const layouts = new WeakMap<SVGSVGElement, Fit>();
function size(svg: SVGSVGElement, width: number, height: number) {
  svg.setAttribute("width", String(width));
  svg.setAttribute("height", String(height));
  svg.setAttribute("viewBox", `0 0 ${width} ${height}`);
}

export function fitDiagram(
  svg: SVGSVGElement,
  available: number,
  natural: number,
) {
  return layouts.get(svg)?.(available) ?? natural;
}

// Balance rows instead of leaving a single dangling node. The same row
// count keeps identical geometry while the panel is being dragged.
export function chainColumns(
  count: number,
  maxNode: number,
  available: number,
) {
  const capacity = Math.max(1, Math.floor((available - 14) / (maxNode + 24)));
  return Math.ceil(count / Math.ceil(count / capacity));
}
function flowLayout(svg: SVGSVGElement, source: string): Fit | undefined {
  // Only fold plain left-to-right chains. Reuse Mermaid's measured boxes,
  // labels, edge markers and IDs, leaving groups and styled edges intact.
  const chain = /^(?:flowchart|graph)\s+LR\s+(.+)$/u.exec(source.trim());
  if (!chain) return;
  const ids = chain[1]
    .split(/\s*-->\s*/)
    .map((s) => /^([\w]+)(?:\[[^[\]<>]+\])?$/.exec(s)?.[1]);
  if (
    ids.length < 4 ||
    ids.length > 100 ||
    ids.includes(undefined) ||
    new Set(ids).size !== ids.length
  )
    return;
  const nodes = Array.from(svg.querySelectorAll<SVGGElement>(".nodes > .node"));
  const paths = Array.from(
    svg.querySelectorAll<SVGPathElement>(".edgePaths > path"),
  );
  if (nodes.length !== ids.length || paths.length !== ids.length - 1) return;
  const rects = nodes.map((n) =>
    n.querySelector(":scope > rect.label-container"),
  );
  const w = rects.map((r) => Number(r?.getAttribute("width")));
  const h = rects.map((r) => Number(r?.getAttribute("height")));
  if (![...w, ...h].every((x) => Number.isFinite(x) && x > 0)) return;
  const maxW = Math.ceil(Math.max(...w)),
    maxH = Math.ceil(Math.max(...h));
  // Very unequal widths waste more space in a grid than the native layout.
  if (maxW > Math.min(...w) * 1.6) return;
  let last = 0,
    width = 0;
  return (available) => {
    const cols = chainColumns(nodes.length, maxW, available);
    if (last === cols) return width;
    last = cols;
    const rows = Math.ceil(nodes.length / cols);
    const side = rows > 1 && cols > 1 ? 19 : 5;
    width = cols * (maxW + 24) - 24 + side * 2;
    const height = rows * (maxH + 36) - 36 + 10;
    size(svg, width, height);
    const x = (i: number) => side + maxW / 2 + (i % cols) * (maxW + 24);
    const y = (i: number) => 5 + maxH / 2 + Math.floor(i / cols) * (maxH + 36);
    nodes.forEach((node, i) =>
      node.setAttribute("transform", `translate(${x(i)},${y(i)})`),
    );
    paths.forEach((path, i) => {
      const j = i + 1;
      const a = x(i) + w[i] / 2,
        b = x(j) - w[j] / 2 - 4;
      if (cols === 1)
        path.setAttribute(
          "d",
          `M${x(i)} ${y(i) + h[i] / 2}V${y(j) - h[j] / 2 - 4}`,
        );
      else if (j % cols) path.setAttribute("d", `M${a} ${y(i)}H${b}`);
      else {
        const mid = (y(i) + y(j)) / 2;
        path.setAttribute(
          "d",
          `M${a} ${y(i)}H${width - 10}q6 0 6 6V${mid - 6}q0 6 -6 6H10q-6 0 -6 6V${y(j) - 6}q0 6 6 6H${b}`,
        );
      }
    });
    return width;
  };
}

type Tick = { x: number; label: string; w: number };
export function visibleTicks(ticks: Tick[], scale: number) {
  const result = new Set<number>();
  // The default time scale can emit noon and midnight with identical day labels.
  // Keep the first tick of each day, reserving room for the end of the range.
  const last = ticks.findLastIndex((t, i) => t.label !== ticks[i - 1]?.label);
  let right = -Infinity;
  for (const [i, t] of ticks.entries()) {
    const x = t.x * scale;
    if (t.label === ticks[i - 1]?.label || x - t.w / 2 < right + 8) continue;
    if (
      i > 0 &&
      i < last &&
      x + t.w / 2 + 8 > ticks[last].x * scale - ticks[last].w / 2
    )
      continue;
    result.add(i);

    right = x + t.w / 2;
  }
  return result;
}

function ganttLayout(svg: SVGSVGElement, font: string): Fit | undefined {
  const width = Number(svg.getAttribute("width")),
    height = Number(svg.getAttribute("height"));
  const grid = svg.querySelector(".grid");
  if (!grid || !width || !height) return;
  const start = Number(
    grid.getAttribute("transform")?.match(/translate\(([\d.]+)/)?.[1],
  );
  const span = Number(
    grid
      .querySelector("path.domain")
      ?.getAttribute("d")
      ?.match(/H([\d.]+)/)?.[1],
  );
  if (!span || !Number.isFinite(start)) return;
  const ticks = Array.from(grid.querySelectorAll<SVGGElement>(".tick")).map(
    (el) => {
      const label = el.querySelector("text")?.textContent ?? "";
      const x = Number(
        el.getAttribute("transform")?.match(/translate\(([\d.]+)/)?.[1],
      );
      return {
        el,
        label,
        x,
        w: Math.ceil(measureWithFallback(label, 11, font)),
      };
    },
  );
  if (!ticks.every((t) => t.label && Number.isFinite(t.x))) return;
  const tasks = Array.from(svg.querySelectorAll<SVGRectElement>("rect.task"));
  const labels = Array.from(
    svg.querySelectorAll<SVGTextElement>("text.taskText"),
  );
  const attr = (el: Element, key: string) => Number(el.getAttribute(key));
  // Shorten the time axis only when every task caption still fits its bar.
  const simple =
    !svg.querySelector(
      "rect:not(.task, .section), path:not(.domain), polygon, .grid ~ .grid",
    ) &&
    tasks.length > 0 &&
    tasks.length === labels.length &&
    !svg.querySelector(
      ".milestone, .exclude-range, .taskTextOutsideLeft, .taskTextOutsideRight, rect[transform], .vert",
    ) &&
    tasks.every(
      (t, i) => t.id + "-text" === labels[i].id && attr(t, "width") > 0,
    );
  const minScale = simple
    ? Math.min(
        1,
        Math.max(
          0.35,
          ...tasks.map(
            (t, i) =>
              (measureWithFallback(labels[i].textContent ?? "", 12, font) +
                10) /
              attr(t, "width"),
          ),
        ),
      )
    : 1;
  const positions = Array.from(
    svg.querySelectorAll(
      "rect.task, text.taskText, rect.section, .titleText, .today line",
    ),
  ).map((el) => ({
    el,
    x: attr(el, "x"),
    w: attr(el, "width"),
    today: attr(el, "x1"),
  }));
  const domain = grid.querySelector("path.domain")!;
  const d = domain.getAttribute("d")!;
  let last = 0;
  return (available) => {
    const range =
      available >= width
        ? span
        : Math.min(
            span,
            Math.max(
              Math.ceil(span * minScale),
              Math.floor((available - width + span) / 12) * 12,
            ),
          );
    const scale = range / span;
    const next = width - span + range;
    if (last === range) return next;
    last = range;
    size(svg, next, height);
    domain.setAttribute("d", d.replace(/H[\d.]+/, "H" + range));
    const visible = visibleTicks(ticks, scale);
    ticks.forEach((tick, i) => {
      tick.el.setAttribute("transform", `translate(${tick.x * scale},0)`);
      tick.el.style.display = visible.has(i) ? "" : "none";
    });
    if (minScale < 1)
      for (const { el, x, w, today } of positions) {
        if (el.matches(".today line")) {
          const pos = String(start + (today - start) * scale);
          el.setAttribute("x1", pos);
          el.setAttribute("x2", pos);
        } else if (el.matches(".section"))
          el.setAttribute("width", String(w - span + range));
        else if (el.matches(".titleText"))
          el.setAttribute("x", String(next / 2));
        else {
          el.setAttribute("x", String(start + (x - start) * scale));
          if (w) el.setAttribute("width", String(w * scale));
        }
      }
    return next;
  };
}

export function prepareDiagram(
  svg: SVGSVGElement,
  source: string,
  variables: Record<string, unknown>,
  font: string,
) {
  if (/^\s*---|%%\{/.test(source)) return;
  let fit: Fit | undefined;
  if (/^\s*stateDiagram/.test(source)) {
    const graph = stateGraph(source);
    if (!graph) return;
    const colors = {
      ink: String(variables.textColor),
      line: String(variables.lineColor),
      fill: String(variables.stateBkg ?? variables.mainBkg),
      label: String(variables.labelBackgroundColor ?? variables.mainBkg),
    };
    let last = 0,
      width = 0;
    fit = (available) => {
      // Only reflow at spacing steps, never scale the text up to fill a panel.
      const target = Math.min(
        600,
        Math.max(288, Math.floor(available / 16) * 16),
      );
      if (last === target) return width;
      const shape = stateLayout(graph, colors, font, target);
      size(svg, shape.width, shape.height);
      svg.innerHTML = shape.content;
      last = target;
      width = shape.width;
      return width;
    };
  } else if (
    /^\s*gantt\b/.test(source) &&
    !/^\s*(?:axisFormat|tickInterval|topAxis)\b/m.test(source)
  )
    fit = ganttLayout(svg, font);
  else if (/^\s*(?:flowchart|graph)\b/.test(source))
    fit = flowLayout(svg, source);
  else if (/^\s*timeline\b/.test(source)) {
    // Detached SVG text has no measurable bounds until the preview is mounted.
    const fallback = Number(svg.getAttribute("width"));
    fit = (available) => {
      if (!svg.isConnected || !svg.clientWidth) return fallback;
      const layout = timelineLayout(svg);
      if (!layout) {
        layouts.delete(svg);
        return fallback;
      }
      layouts.set(svg, layout);
      return layout(available);
    };
  } else if (/^\s*(?:C4Context|journey|pie)\b/.test(source)) {
    const kind = source.trim().split(/\s/)[0];
    if (kind !== "pie" && !Object.keys(compactOptions(source)).length) return;
    if (kind === "journey" && typeof variables.textColor === "string") {
      for (const el of Array.from(
        svg.querySelectorAll<SVGElement>(
          "text.journey-section,text.journey-section tspan",
        ),
      ))
        el.style.setProperty("fill", variables.textColor, "important");
    }
    fit = () => {
      if (!svg.isConnected || !svg.clientWidth)
        return Number(svg.getAttribute("width"));
      layouts.delete(svg);
      return compactBounds(svg, kind) ?? Number(svg.getAttribute("width"));
    };
  }
  if (fit) layouts.set(svg, fit);
}
