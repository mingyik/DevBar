import type { MermaidConfig } from "mermaid";

// Keep native space for dense data, long captions and explicit configuration.
export function compactOptions(source: string): MermaidConfig {
  const lines = source
    .trim()
    .split(/\r?\n/)
    .map((s) => s.trim())
    .filter(Boolean);
  const type = lines.shift();
  if (!lines.length || /%%\{|^---/.test(source)) return {};
  const short = (n: number) => lines.every((s) => Array.from(s).length <= n);
  if (
    type === "journey" &&
    short(14) &&
    lines.every(
      (l) =>
        l.split(":")[0].replace(/^(?:section|title) /, "").length <= 5 &&
        !l.includes(",") &&
        (l.split(":")[2]?.trim().length ?? 0) <= 3,
    )
  )
    return {
      journey: {
        textPlacement: "tspan",
        width: 92,
        height: 38,
        leftMargin: 86,
        taskMargin: 18,
        diagramMarginX: 8,
      },
    };
  if (
    type === "quadrantChart" &&
    lines.length <= 9 &&
    short(20) &&
    !lines.some((l) => l.startsWith("quadrant-"))
  )
    return {
      quadrantChart: { chartWidth: 320, chartHeight: 320, titleFontSize: 18 },
    };
  if (
    /^sankey(?:-beta)?$/.test(type ?? "") &&
    lines.length <= 4 &&
    lines.every((l) => /^[^,"]{1,8},[^,"]{1,8},[\d.]+$/.test(l))
  )
    return { sankey: { width: 324, height: 202 } };
  if (/^xychart(?:-beta)?$/.test(type ?? "") && short(70)) {
    const series = lines.filter((l) => /^(bar|line)\s*\[/.test(l));
    const count = Math.max(...series.map((l) => l.split(",").length));
    if (
      count > 0 &&
      count <= 8 &&
      lines.every((l) => !l.startsWith("x-axis") || l.length <= count * 7 + 9)
    )
      return {
        xyChart: { width: Math.max(300, count * 72 + 48), height: 246 },
      };
  }
  if (
    type === "C4Context" &&
    short(42) &&
    lines.every((l) => /^(?:title |Person\(|System\(|Rel\()/.test(l)) &&
    lines.every((l) =>
      Array.from(l.matchAll(/"([^"]*)"/g)).every((m) => m[1].length <= 10),
    )
  )
    return {
      c4: {
        diagramMarginX: 12,
        diagramMarginY: 12,
        c4ShapeMargin: 36,
        width: 124,
        height: 76,
      },
    };
  return {};
}

export function compactBounds(svg: SVGSVGElement, kind: string) {
  if (kind === "journey") compactJourney(svg);
  if (kind === "C4Context" && svg.querySelectorAll(".c4-shape").length === 2) {
    const links = svg.querySelectorAll("line[marker-end]");
    if (links.length === 1) {
      const edge = links[0];
      const label = edge.parentElement?.querySelector<SVGTextElement>("text");
      const start = Number(edge.getAttribute("x1")),
        end = Number(edge.getAttribute("x2"));
      if (label && label.getBBox().width + 14 < Math.abs(end - start)) {
        label.setAttribute("x", String((start + end) / 2));
        label.setAttribute("transform", "translate(0,-12)");
      }
    }
  }
  const title = svg.querySelector<SVGTextElement>(":scope > text:not(.legend)");
  if (kind === "pie") {
    const circle = svg.querySelector(".pieOuterCircle");
    const plot = circle?.parentElement;
    const group = plot?.parentElement;
    const items = Array.from(svg.querySelectorAll<SVGGElement>("g.legend"));
    if (
      !plot ||
      !group ||
      !items.length ||
      items.length > 6 ||
      circle?.getAttribute("r") !== "186"
    )
      return;
    const widths = items.map((g) => Math.ceil(g.getBBox().width) + 16);
    const total = widths.reduce((a, b) => a + b, 0);
    const heading = group.querySelector<SVGTextElement>(".pieTitleText");
    if (total > 320 || (heading && heading.getBBox().width > 300)) return;
    group.setAttribute("transform", "translate(160,184)");
    plot.setAttribute("transform", "scale(.78)");
    heading?.setAttribute("y", "-156");
    let x = -total / 2 + 8;
    items.forEach((g, i) => {
      g.setAttribute("transform", `translate(${x},158)`);
      x += widths[i];
    });
  } else if (title) {
    title.setAttribute("font-size", "19");
    title.setAttribute("text-anchor", "middle");
    title.style.display = "none";
    const content = svg.getBBox();
    title.style.removeProperty("display");
    title.setAttribute("x", String(content.x + content.width / 2));
    title.setAttribute("y", String(content.y - 14));
  }
  const b = svg.getBBox();
  if (!b.width || !b.height) return;
  const w = Math.ceil(b.width) + 20,
    h = Math.ceil(b.height) + 20;
  svg.setAttribute("viewBox", `${b.x - 10} ${b.y - 10} ${w} ${h}`);
  svg.setAttribute("width", String(w));
  svg.setAttribute("height", String(h));
  return w;
}

// Keep the score scale linear. Move each face together with its eyes and mouth.
function compactJourney(svg: SVGSVGElement) {
  const axis = svg.querySelector(":scope > line");
  const faces = Array.from(svg.querySelectorAll("circle.face"));
  const blocks = Array.from(svg.querySelectorAll("rect.task"));
  if (
    !axis ||
    !faces.length ||
    faces.length !== blocks.length ||
    blocks[0].getAttribute("height") !== "38"
  )
    return;
  let right = 0;
  for (const block of blocks) {
    right = Math.max(
      right,
      Number(block.getAttribute("x")) + Number(block.getAttribute("width")),
    );
  }
  for (const face of faces) {
    const group = face.parentElement;
    const line = group?.querySelector("line.task-line");
    if (!group || !line) continue;
    const old = Number(face.getAttribute("cy"));
    const y = 202 + (old - 300) * 0.6;
    face.setAttribute("cy", String(y));
    face.nextElementSibling?.setAttribute(
      "transform",
      `translate(0,${y - old})`,
    );
    line.setAttribute("y2", String(y));
    for (const item of Array.from(
      group.querySelectorAll("rect.task,text.task,circle[class^=actor-]"),
    ))
      item.setAttribute("transform", "translate(0,20)");
  }
  axis.setAttribute("x2", String(right + 4));
  axis.setAttribute("y1", "166");
  axis.setAttribute("y2", "166");
}
