import {
  composite,
  contrast,
  parseColor,
  partitionPaint,
  readableInk,
} from "./diagram-contrast";

const candidates: Record<string, string> = {
  "flowchart-v2":
    ".node .label-container[style*=fill], .cluster > rect[style*=fill]",
  gantt: "text.taskText",
  journey: "text.journey-section",
  gitGraph: "g.branchLabel",
  mindmap: ".section-root",
  timeline: ".timeline-node",
  c4: ".c4-shape",
  er: ".edgeLabel",
  stateDiagram: ".statediagram-note",
  sankey: ".node-labels",
  xychart: '[class^="bar-plot-"] rect',
  quadrantChart: ".border line",
};

// Resolve library CSS (including classDef and nested tspans) in isolation, once
// on a cache miss. Collect writes after the style reads, without measuring layout.
export function correctChartLabels(
  svg: string,
  background: string | undefined,
) {
  const role = /aria-roledescription="([^"]+)"/.exec(svg)?.[1];
  if (!role || !Object.hasOwn(candidates, role)) return svg;
  const template = document.createElement("template");
  template.innerHTML = svg;
  const root = template.content.querySelector("svg");
  if (
    !root ||
    !root.querySelector(candidates[role]) ||
    root.querySelector("script,foreignObject,image")
  )
    return svg;
  const host = document.createElement("div");
  host.style.cssText =
    "position:fixed;visibility:hidden;contain:strict;pointer-events:none";
  const shadow = host.attachShadow({ mode: "closed" });
  if (background) host.style.backgroundColor = background;
  shadow.append(root);
  document.body.append(host);
  try {
    const substrate = background
      ? getComputedStyle(host).backgroundColor
      : getComputedStyle(document.documentElement)
          .getPropertyValue("--snapshot-background")
          .trim();
    const base = parseColor(substrate);
    if (!base?.a) return svg;
    const writes: (() => void)[] = [];
    const all = (selector: string) =>
      Array.from(root.querySelectorAll<SVGElement>(selector));
    const paint = (
      label: Element | null,
      shape: Element | null,
      partition = false,
    ) => {
      if (!label || !shape) return;
      const style = getComputedStyle(shape);
      const fill = parseColor(style.fill);
      if (!fill) return;
      const opacity = Number(style.fillOpacity) * Number(style.opacity);
      if (!opacity || !fill.a) return;
      const background = composite(fill, base, opacity);
      const texts = label.matches("text")
        ? [label]
        : Array.from(label.querySelectorAll("text"));
      for (const text of texts) {
        const leaves = Array.from(
          text.querySelectorAll<SVGElement>("tspan:not(:has(tspan))"),
        );
        for (const leaf of leaves.length ? leaves : [text as SVGElement]) {
          const ink = parseColor(getComputedStyle(leaf).fill);
          if (!ink?.a) continue;
          if (partition) {
            const adjusted = partitionPaint(fill, base, ink, opacity);
            if (adjusted)
              writes.push(() =>
                (shape as SVGElement).style.setProperty(
                  "fill",
                  adjusted.fill,
                  "important",
                ),
              );
            return;
          }
          const next = readableInk(ink, background);
          if (next)
            writes.push(() =>
              leaf.style.setProperty("fill", next, "important"),
            );
        }
      }
    };
    function strengthenStroke(
      element: SVGElement,
      paper: NonNullable<ReturnType<typeof parseColor>>,
      outline = false,
    ) {
      const style = getComputedStyle(element);
      const ink = parseColor(outline ? style.fill : style.stroke);
      if (!ink) return;
      const next = readableInk(ink, paper, 3);
      if (next)
        writes.push(() => {
          element.style.setProperty("stroke", next, "important");
          if (outline) element.style.strokeWidth = "1.25";
        });
    }
    switch (role) {
      case "flowchart-v2":
        for (const shape of all(candidates[role])) {
          const group = shape.parentElement;
          const cluster = group?.classList.contains("cluster");
          paint(
            group?.querySelector(
              cluster ? ":scope > .cluster-label" : ":scope > .label",
            ) ?? null,
            shape,
            cluster,
          );
        }
        break;
      case "gantt":
        for (const line of all(".today line")) {
          const x = Number(line.getAttribute("x1"));
          const style = getComputedStyle(line);
          const stroke = parseColor(style.stroke);
          if (!stroke || contrast(stroke, base) < 3) continue;
          const overlaps = all("rect.task").some((task) => {
            const start = Number(task.getAttribute("x"));
            if (x < start || x > start + Number(task.getAttribute("width")))
              return false;
            const fill = parseColor(getComputedStyle(task).fill);
            return (
              fill && contrast(stroke, fill) < 3 && contrast(base, fill) >= 3
            );
          });
          if (overlaps) {
            // Keep the original marker and let the existing .today line fitting move both.
            const outline = line.cloneNode(false) as SVGElement;
            outline.removeAttribute("id");
            outline.style.setProperty("stroke", substrate, "important");
            outline.style.setProperty(
              "stroke-width",
              String(parseFloat(style.strokeWidth) + 2),
              "important",
            );
            writes.push(() => line.before(outline));
          }
        }
        for (const text of all("text.taskText")) {
          if (
            text.id.endsWith("-text") &&
            !text.matches(".taskTextOutsideLeft, .taskTextOutsideRight")
          )
            paint(text, shadow.getElementById(text.id.slice(0, -5)));
        }
        break;
      case "journey":
        for (const text of all("text.journey-section"))
          paint(text, text.previousElementSibling);
        break;
      case "xychart": {
        const plot = root.querySelector(".main > rect.background");
        const paper = plot && parseColor(getComputedStyle(plot).fill);
        if (paper)
          for (const bar of all(candidates[role])) {
            if (parseFloat(getComputedStyle(bar).strokeWidth) === 0)
              strengthenStroke(bar, paper, true);
          }
        break;
      }
      case "quadrantChart": {
        const surfaces = all(".quadrant rect").map((rect) =>
          parseColor(getComputedStyle(rect).fill),
        );
        for (const line of all(candidates[role])) {
          const stroke = parseColor(getComputedStyle(line).stroke);
          if (!stroke) continue;
          const paper = surfaces.reduce<typeof base>(
            (worst, c) =>
              c && contrast(stroke, c) < contrast(stroke, worst) ? c : worst,
            base,
          );
          strengthenStroke(line, paper);
        }
        break;
      }
      case "gitGraph":
        for (const path of all(
          ".commit-arrows .arrow, .commit-bullets circle.commit:not(.commit-merge)",
        ))
          strengthenStroke(path, base);
        for (const label of all("g.branchLabel"))
          paint(label, label.previousElementSibling);
        break;
      case "sankey": {
        // Ribbons are gradients, not solid rectangles. Use a narrow knockout
        // only if a blended stop would obscure the labels.
        const alpha = Number(
          root.querySelector(".links")?.getAttribute("stroke-opacity") ?? 1,
        );
        const stops = all(".links stop").map((stop) =>
          parseColor(getComputedStyle(stop).stopColor),
        );
        for (const text of all(".node-labels text")) {
          const ink = parseColor(getComputedStyle(text).fill);
          if (
            ink &&
            contrast(ink, base) >= 4.5 &&
            stops.some(
              (c) => c && contrast(ink, composite(c, base, alpha)) < 4.5,
            )
          ) {
            writes.push(() => {
              text.style.paintOrder = "stroke fill";
              text.style.stroke = substrate;
              text.style.strokeWidth = "3";
              text.style.strokeLinejoin = "round";
            });
          }
        }
        break;
      }
      default: {
        const shapeSelector: Record<string, string> = {
          timeline: ".node-bkg",
          mindmap: ".label-container",
          c4: "rect.label-container, .label-container > rect",
          er: "rect.background",
          stateDiagram: ".label-container path",
        };
        for (const label of all(candidates[role]))
          paint(label, label.querySelector(shapeSelector[role]));
      }
    }
    if (!writes.length) return svg;
    for (const write of writes) write();
    return root.outerHTML;
  } finally {
    host.remove();
  }
}
