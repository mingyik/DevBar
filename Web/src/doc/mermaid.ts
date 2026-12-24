import { correctChartLabels } from "./chart-labels";
import { compactOptions } from "./compact-chart";
import { fitDiagram, prepareDiagram } from "./diagram-fit";
import type { MermaidConfig } from "mermaid";
import type { Theme } from "./highlight";
import { BoundedTextCache } from "../bounded-text-cache";
import {
  extractSequenceData,
  renderSequenceDiagram,
  styleNativeSequence,
} from "./sequence";
export const LAYOUT = "dagre" as const;
export const SYSTEM_FONT = "-apple-system, BlinkMacSystemFont, sans-serif";
const MIN_DIAGRAM_SCALE = 0.88;
let library: Promise<(typeof import("mermaid"))["default"]> | undefined;
let queue: Promise<unknown> = Promise.resolve();
let nonce = 0;
const cache = new BoundedTextCache(64, 8 * 1024 * 1024);
const palettes: Partial<Record<Theme, Record<string, unknown>>> = {};
const backgrounds: Partial<Record<Theme, string>> = {};
export function loadMermaid() {
  return (library ??= import("mermaid").then((m) => m.default));
}
export function mermaidOptions(theme: Theme): MermaidConfig {
  return {
    journey: { textPlacement: "tspan" },
    gantt: { useMaxWidth: false, useWidth: 640, rightPadding: 44 },
    timeline: { leftMargin: 24, padding: 14 },
    c4: { diagramMarginX: 24, diagramMarginY: 24, c4ShapeMargin: 44 },
    startOnLoad: false,
    securityLevel: "strict",
    theme: theme === "dark" ? "dark" : "default",
    fontFamily: SYSTEM_FONT,
    look: "classic",
    htmlLabels: false,
    layout: LAYOUT,
    flowchart: {
      htmlLabels: false,
      useMaxWidth: false,
      diagramPadding: 4,
      minNodeWidth: 0,
      padding: 8,
      nodeSpacing: 26,
      rankSpacing: 30,
      subGraphTitleMargin: { top: 2, bottom: 4 },
    },
    state: {
      minNodeWidth: 50,
      useMaxWidth: false,
      nodeSpacing: 26,
      rankSpacing: 30,
    },
    class: {
      useMaxWidth: false,
      diagramPadding: 4,
      nodeSpacing: 26,
      rankSpacing: 30,
    },
    er: {
      useMaxWidth: false,
      diagramPadding: 8,
      nodeSpacing: 60,
      rankSpacing: 40,
      entityPadding: 10,
      minEntityWidth: 88,
      minEntityHeight: 60,
    },
    sequence: {
      diagramMarginX: 30,
      diagramMarginY: 8,
      actorMargin: 24,
      width: 110,
      height: 40,
      boxMargin: 14,
      boxTextMargin: 5,
      noteMargin: 6,
      messageMargin: 20,
    },
    suppressErrorRendering: true,
    secure: [
      "secure",
      "securityLevel",
      "startOnLoad",
      "maxTextSize",
      "suppressErrorRendering",
      "maxEdges",
      "theme",
      "themeVariables",
      "themeCSS",
      "look",
      "fontFamily",
      "darkMode",
      "htmlLabels",
      "layout",
    ],
  };
}
/** Only fixes unreadable parts found in the official themes; palettes stay official. */
export function textContrastKind(
  source: string,
  theme: Theme,
):
  | "journey"
  | "c4"
  | "sankey"
  | "darkMindmap"
  | "lightMindmap"
  | "darkTimeline"
  | null {
  if (
    /\$\w*Color\s*=|Update(?:Element|Rel)Style\s*\(|^\s*(?:classDef|style)\s/m.test(
      source,
    ) ||
    /%%\{\s*init\b[\s\S]*?themeVariables\s*:/m.test(source)
  )
    return null;
  if (theme === "light" && /^\s*journey\b/m.test(source)) return "journey";
  if (
    theme === "dark" &&
    /^\s*C4(?:Context|Container|Component|Dynamic|Deployment)\b/m.test(source)
  )
    return "c4";
  if (theme === "dark" && /^\s*sankey(?:-beta)?\b/m.test(source))
    return "sankey";
  if (/^\s*mindmap\b/m.test(source))
    return theme === "dark" ? "darkMindmap" : "lightMindmap";
  if (theme === "dark" && /^\s*timeline\b/m.test(source)) return "darkTimeline";
  return null;
}
function correctKnownContrast(
  svg: string,
  kind: NonNullable<ReturnType<typeof textContrastKind>>,
  themeVariables: MermaidConfig["themeVariables"],
) {
  const template = document.createElement("template");
  template.innerHTML = svg;
  const textColor = themeVariables?.textColor;
  const lineColor = themeVariables?.lineColor;
  if (typeof lineColor === "string") {
    if (kind === "darkMindmap" || kind === "lightMindmap") {
      for (const edge of Array.from(
        template.content.querySelectorAll<SVGElement>("path.edge"),
      ))
        edge.style.setProperty("stroke", lineColor, "important");
    }
    if (kind === "darkTimeline") {
      const fillColor = themeVariables?.secondaryColor;
      for (const block of Array.from(
        template.content.querySelectorAll<SVGElement>(
          ".timeline-node .node-bkg",
        ),
      )) {
        if (typeof fillColor === "string")
          block.style.setProperty("fill", fillColor, "important");
        block.style.setProperty("stroke", lineColor, "important");
        block.style.setProperty("stroke-width", "1", "important");
      }
    }
  }
  if (kind === "c4" && typeof lineColor === "string") {
    for (const line of Array.from(
      template.content.querySelectorAll<SVGElement>(
        "path[marker-end],line[marker-end]",
      ),
    ))
      line.style.setProperty("stroke", lineColor, "important");
  }
  if (kind === "darkMindmap" && typeof textColor === "string") {
    for (const label of Array.from(
      template.content.querySelectorAll<SVGElement>(
        ".section-root text, .section-root tspan, .section-root span",
      ),
    )) {
      label.style.setProperty("fill", textColor, "important");
      label.style.setProperty("color", textColor, "important");
    }
  } else if (
    (kind === "journey" || kind === "c4" || kind === "sankey") &&
    typeof textColor === "string"
  ) {
    for (const label of Array.from(
      template.content.querySelectorAll<SVGElement>("text,tspan"),
    ))
      label.style.setProperty("fill", textColor, "important");
  }
  return template.innerHTML;
}
export function styleFlowLabels(root: SVGSVGElement, theme: Theme) {
  for (const rect of Array.from(
    root.querySelectorAll<SVGRectElement>(".edgeLabel rect.background"),
  )) {
    const width = Number(rect.getAttribute("width")),
      height = Number(rect.getAttribute("height"));
    if (!(width > 0 && height > 0)) continue;
    rect.setAttribute("x", String(Number(rect.getAttribute("x")) - 3));
    rect.setAttribute("y", String(Number(rect.getAttribute("y")) - 1));
    rect.setAttribute("width", String(width + 6));
    rect.setAttribute("height", String(height + 2));
    rect.setAttribute("rx", "3");
    rect.style.setProperty(
      "opacity",
      theme === "dark" ? "0.84" : "0.9",
      "important",
    );
  }
}

export function normalizeSvg(
  svg: string,
  sequence?: { theme: Theme; variables: Record<string, unknown> },
  initial = false,
  theme?: Theme,
): string {
  const template = document.createElement("template");
  template.innerHTML = svg;
  const root = template.content.querySelector("svg");
  if (!root) throw new Error("图表没有返回 SVG");
  const box = root
    .getAttribute("viewBox")
    ?.split(/[\s,]+/)
    .map(Number);
  if (
    !box ||
    box.length !== 4 ||
    !box.every(Number.isFinite) ||
    box[2] <= 0 ||
    box[3] <= 0
  )
    throw new Error("图表尺寸无效");
  if (
    initial &&
    root.getAttribute("aria-roledescription")?.startsWith("xychart")
  ) {
    // Leave room for the first and last tick labels outside the plot.
    box[0] -= 10;
    box[1] -= 10;
    box[2] += 20;
    box[3] += 20;
    root.setAttribute("viewBox", box.join(" "));
  }
  if (
    initial &&
    theme &&
    root.getAttribute("aria-roledescription")?.startsWith("flowchart")
  )
    styleFlowLabels(root, theme);
  if (sequence) styleNativeSequence(root, sequence.theme, sequence.variables);
  root.style.removeProperty("max-width");
  root.style.removeProperty("width");
  root.style.removeProperty("height");
  root.setAttribute("width", String(box[2]));
  root.setAttribute("height", String(box[3]));
  root.setAttribute("xmlns", "http://www.w3.org/2000/svg");
  return root.outerHTML;
}
function hasSequenceInitConfig(source: string): boolean {
  return /^\s*---(?:\r?\n|$)/.test(source) || /%%\{\s*init\b/.test(source);
}
async function generate(source: string, theme: Theme): Promise<string> {
  const key = JSON.stringify([source, theme]);
  const existing = cache.get(key);
  if (existing) return existing;
  const m = await loadMermaid();
  m.initialize({ ...mermaidOptions(theme), ...compactOptions(source) });
  palettes[theme] = m.mermaidAPI.getConfig().themeVariables as Record<
    string,
    unknown
  >;
  backgrounds[theme] = m.mermaidAPI.getConfig().themeVariables?.background;
  const parsed = await m.parse(source);
  if (parsed.diagramType === "sequence" && !hasSequenceInitConfig(source)) {
    try {
      const diagram = await m.mermaidAPI.getDiagramFromText(source);
      const data = extractSequenceData(diagram.db);
      if (data) {
        const variables = (m.mermaidAPI.getConfig().themeVariables ??
          {}) as Record<string, unknown>;
        const fontFamily =
          typeof variables.fontFamily === "string"
            ? variables.fontFamily
            : SYSTEM_FONT;
        const fontMatch = /(\d+(?:\.\d+)?)px/.exec(
          String(variables.fontSize ?? ""),
        );
        const custom = renderSequenceDiagram(data, {
          themeVariables: variables,
          theme,
          fontFamily,
          fontSize: fontMatch ? Number(fontMatch[1]) : 16,
        });
        if (custom) {
          cache.set(key, custom);
          return custom;
        }
      }
    } catch {
      m.initialize(mermaidOptions(theme));
    }
  }
  const { svg } = await m.render("mmd-" + ++nonce, source);
  let normalized = normalizeSvg(
    svg,
    parsed.diagramType === "sequence"
      ? { theme, variables: m.mermaidAPI.getConfig().themeVariables ?? {} }
      : undefined,
    true,
    theme,
  );
  const contrastKind = textContrastKind(source, theme);
  if (contrastKind)
    normalized = correctKnownContrast(
      normalized,
      contrastKind,
      m.mermaidAPI.getConfig().themeVariables,
    );
  normalized = correctChartLabels(normalized, backgrounds[theme]);
  cache.set(key, normalized);
  return normalized;
}
export function releaseMermaidCache(): void {
  cache.clear();
}
export function renderMermaid(source: string, theme: Theme): Promise<string> {
  const cached = cache.get(JSON.stringify([source, theme]));
  if (cached !== undefined) return Promise.resolve(cached);
  const result = queue.then(() => generate(source, theme));
  queue = result.catch(() => {});
  return result;
}
export async function renderMermaidElements(
  root: HTMLElement,
  theme: Theme,
  isCancelled?: () => boolean,
  elements = Array.from(root.querySelectorAll<HTMLElement>(".mmd[data-src]")),
) {
  for (const element of elements) {
    if (isCancelled?.()) return;
    const source = element.dataset.src ?? "";
    try {
      const svg = await renderMermaid(source, theme);
      if (isCancelled?.()) return;
      element.innerHTML = svg;
      const rendered = element.querySelector("svg");
      const scroller = element.ownerDocument.createElement("div");
      scroller.className = "mmd-scroll";
      if (rendered) {
        prepareDiagram(rendered, source, palettes[theme] ?? {}, SYSTEM_FONT);
        scroller.append(rendered);
      }
      element.replaceChildren(scroller);
      element.classList.remove("mmd-error");
    } catch (error) {
      if (isCancelled?.()) return;
      element.replaceChildren();
      element.classList.add("mmd-error");
      const title = document.createElement("strong");
      title.textContent = "⚠ Mermaid 语法错误";
      const detail = document.createElement("pre");
      detail.textContent =
        error instanceof Error ? error.message : "图表无法渲染";
      element.append(title, detail);
    }
  }
}
/** Keep readable diagram text while narrowing, then continue with horizontal scroll. */
export function fittedDiagramWidth(
  naturalWidth: number,
  availableWidth: number,
): number {
  if (!(naturalWidth > 0) || !(availableWidth > 0)) return naturalWidth;
  if (availableWidth >= naturalWidth) return naturalWidth;
  return Math.max(availableWidth, naturalWidth * MIN_DIAGRAM_SCALE);
}

/** Resize rendered diagrams without replacing the SVG, surrounding text, or images. */
export function fitMermaidElements(root: HTMLElement): void {
  const scrollers = root.querySelectorAll<HTMLElement>(".mmd-scroll");
  if (scrollers.length === 0) return;
  // Read every container before updating styles to avoid repeated layouts on resize.
  const widths = Array.from(scrollers, (scroller) => {
    const svg = scroller.querySelector("svg");
    const natural =
      Number(svg?.getAttribute("width")) ||
      Number(svg?.getAttribute("viewBox")?.split(/\s+/)[2]);
    const parent = scroller.parentElement;
    if (!svg || !parent || !(natural > 0)) return;
    const style = parent.ownerDocument.defaultView?.getComputedStyle(parent);
    const padding =
      (Number.parseFloat(style?.paddingLeft ?? "") || 0) +
      (Number.parseFloat(style?.paddingRight ?? "") || 0);
    return { scroller, svg, natural, width: parent.clientWidth, padding };
  });
  for (const entry of widths) {
    if (!entry || entry.width <= 0) continue;
    const { scroller, natural, width, padding } = entry;
    const { gutter, display } = diagramLayout(
      fitDiagram(entry.svg, width, natural),
      width,
      padding,
    );
    for (const [key, value] of [
      ["--mmd-svg-width", display],
      ["--mmd-gutter", gutter],
    ] as const) {
      const next = Math.round(value * 100) / 100 + "px";
      if (scroller.style.getPropertyValue(key) !== next)
        scroller.style.setProperty(key, next);
    }
  }
}

export function diagramLayout(natural: number, width: number, padding: number) {
  // Borrow the card's side padding before scaling any text.
  const gutter = Math.min(padding, Math.max(0, natural + padding - width)) / 2;
  return {
    gutter,
    display: fittedDiagramWidth(natural, width - padding + 2 * gutter),
  };
}

/** Only produces image bytes. The host owns clipboard access. */
export async function svgToPngBase64(
  svg: string,
  theme: Theme,
): Promise<string> {
  const normalized = normalizeSvg(svg);
  const template = document.createElement("template");
  template.innerHTML = normalized;
  const node = template.content.querySelector("svg")!;
  const width = Number(node.getAttribute("width")),
    height = Number(node.getAttribute("height"));
  const pixels = pngDimensions(width, height);
  const image = new Image();
  image.src =
    "data:image/svg+xml;charset=utf-8," + encodeURIComponent(normalized);
  await image.decode();
  const canvas = document.createElement("canvas");
  canvas.width = pixels.width;
  canvas.height = pixels.height;
  const context = canvas.getContext("2d");
  if (!context) throw new Error("无法创建图片");
  context.fillStyle =
    backgrounds[theme] ??
    getComputedStyle(document.documentElement)
      .getPropertyValue("--snapshot-background")
      .trim();
  context.fillRect(0, 0, canvas.width, canvas.height);
  context.drawImage(image, 0, 0, canvas.width, canvas.height);
  const blob = await new Promise<Blob>((resolve, reject) =>
    canvas.toBlob(
      (b) => (b ? resolve(b) : reject(new Error("图片生成失败"))),
      "image/png",
    ),
  );
  const bytes = new Uint8Array(await blob.arrayBuffer());
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary);
}

export function pngDimensions(width: number, height: number) {
  const w = Math.ceil(width * 2),
    h = Math.ceil(height * 2);
  if (
    !Number.isFinite(w) ||
    !Number.isFinite(h) ||
    w <= 0 ||
    h <= 0 ||
    w > 8192 ||
    h > 8192 ||
    w * h * 4 > 64000000
  )
    throw new Error("图表过大，无法生成图片");
  return { width: w, height: h };
}
