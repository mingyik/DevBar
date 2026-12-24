import { parseColor, partitionPaint } from "./diagram-contrast";
import { measureWithFallback, escapeXml } from "./svg-text";
export interface SequenceActor {
  id: string;
  label: string;
  type: string;
  links: Record<string, unknown>;
  properties: Record<string, unknown>;
}
export interface SequenceMessage {
  id?: string;
  from?: string;
  to?: string;
  message?: string;
  type?: number;
  placement?: number;
  activate?: boolean;
  centralConnection?: number;
  wrap?: boolean;
}
export interface SequenceData {
  actors: SequenceActor[];
  messages: SequenceMessage[];
  boxCount: number;
  title: string;
  sequenceNumbers: boolean;
  created: number;
  destroyed: number;
}
export interface SequenceRenderOptions {
  themeVariables: Record<string, unknown>;
  theme?: "light" | "dark";
  fontFamily?: string;
  fontSize?: number;
  measureText?: (text: string, fontSize: number) => number;
}
type SequenceNode = MessageNode | NoteNode | FrameNode;
interface MessageNode {
  kind: "message";
  from: number;
  to: number;
  lines: string[];
  width: number;
  arrow: 0 | 1 | 2 | 3 | 4 | 5;
  dotted: boolean;
}
interface NoteNode {
  kind: "note";
  placement: 0 | 1 | 2;
  from: number;
  to: number;
  lines: string[];
  width: number;
}
interface FrameBranch {
  label: string;
  lines: string[];
  width: number;
  items: SequenceNode[];
}
interface FrameNode {
  kind: "frame";
  frameKind: "loop" | "alt" | "opt" | "par";
  branches: FrameBranch[];
  coverage: number[];
  left: number;
  right: number;
}
const ACTOR_PADDING_X = 20;
const ACTOR_PADDING_Y = 6;
const ACTOR_MIN_WIDTH = 76;
// Leave a small gutter; solveColumns expands it for messages and notes.
const ACTOR_COLUMN_GAP = 12;
const ACTOR_TO_CONTENT_GAP = 12;
const CONTENT_TO_ACTOR_GAP = 12;
const HORIZONTAL_PADDING = 12;
const VERTICAL_PADDING = 8;
const LINE_HEIGHT_RATIO = 1.25;
const MESSAGE_LABEL_PADDING = 22;
const MESSAGE_GAP_AFTER = 11;
const MESSAGE_LABEL_TO_LINE = 2;
const SELF_LOOP_WIDTH = 24;
const SELF_LOOP_HEIGHT = 18;
const SELF_LABEL_OFFSET = 8;
const NOTE_PADDING_X = 10;
const NOTE_PADDING_Y = 4;
const NOTE_WRAP_WIDTH = 240;
const NOTE_SIDE_GAP = 12;
const NOTE_AFTER = 8;
const NOTE_TONES = {
  light: { fill: "0.42", stroke: "0.7" },
  dark: { fill: "0.17", stroke: "0.76" },
} as const;
const FRAME_TAB_PADDING_X = 8;
const FRAME_PADDING_BOTTOM = 4;
const FRAME_GAP_AFTER = 6;

const FRAME_LABEL_WRAP_WIDTH = 280;
const FRAME_HEADER_TOP = 4;
const MAX_ARROW_LABEL_WIDTH = 320;
const SUPPORTED_FRAME_STARTS = new Map<number, FrameNode["frameKind"]>([
  [10, "loop"],
  [12, "alt"],
  [15, "opt"],
  [19, "par"],
]);
const SUPPORTED_FRAME_ENDS = new Map<number, FrameNode["frameKind"]>([
  [11, "loop"],
  [14, "alt"],
  [16, "opt"],
  [21, "par"],
]);
function textLinesWithBreaks(text: string): string[] {
  return text
    .replace(/<br\s*\/?>/gi, "\n")
    .split("\n")
    .map((line) => line.trim());
}
function wrapLines(
  lines: string[],
  maxWidth: number,
  measure: (text: string) => number,
): string[] {
  const output: string[] = [];
  for (const line of lines) {
    if (!line) {
      output.push("");
      continue;
    }
    if (measure(line) <= maxWidth) {
      output.push(line);
      continue;
    }
    let current = "";
    for (const char of Array.from(line)) {
      const next = current + char;
      if (current && measure(next) > maxWidth) {
        output.push(current);
        current = char;
      } else current = next;
    }
    if (current) output.push(current);
  }
  return output;
}
function bracketLabel(label: string): string {
  const trimmed = label.trim();
  if (!trimmed) return "";
  return /^\[[\s\S]*\]$/.test(trimmed) ? trimmed : `[${trimmed}]`;
}
function maxLineWidth(
  lines: string[],
  measure: (text: string) => number,
): number {
  return lines.reduce((width, line) => Math.max(width, measure(line)), 0);
}

export function extractSequenceData(db: unknown): SequenceData | null {
  if (!db || typeof db !== "object") return null;
  const candidate = db as {
    getActors?: () => Map<string, Record<string, unknown>>;
    getMessages?: () => SequenceMessage[];
    getBoxes?: () => unknown[];
    getDiagramTitle?: () => string;
    getAccTitle?: () => string;
    getAccDescription?: () => string;
    showSequenceNumbers?: () => boolean;
    getCreatedActors?: () => Map<string, number>;
    getDestroyedActors?: () => Map<string, number>;
  };
  if (
    typeof candidate.getActors !== "function" ||
    typeof candidate.getMessages !== "function" ||
    typeof candidate.getBoxes !== "function" ||
    typeof candidate.getDiagramTitle !== "function"
  )
    return null;
  const actorMap = candidate.getActors();
  const actors: SequenceActor[] = [];
  for (const [id, raw] of actorMap) {
    const type = typeof raw.type === "string" ? raw.type : "participant";
    if (type !== "participant" && type !== "actor") return null;
    const links =
      raw.links && typeof raw.links === "object"
        ? (raw.links as Record<string, unknown>)
        : {};
    const properties =
      raw.properties && typeof raw.properties === "object"
        ? (raw.properties as Record<string, unknown>)
        : {};
    if (Object.keys(links).length > 0 || Object.keys(properties).length > 0)
      return null;
    const label =
      typeof raw.description === "string" && raw.description
        ? raw.description
        : typeof raw.name === "string"
          ? raw.name
          : id;
    actors.push({ id, label, type, links, properties });
  }
  if (actors.length === 0) return null;
  const messages = candidate.getMessages();
  if (!Array.isArray(messages) || messages.length === 0) return null;
  for (const message of messages) {
    const type = message.type;
    if (
      type === undefined ||
      ![0, 1, 2, 3, 4, 5, 6, 10, 11, 12, 13, 14, 15, 16, 19, 20, 21].includes(
        type,
      )
    )
      return null;
    if (
      (type <= 6 || type === 2) &&
      (typeof message.from !== "string" ||
        typeof message.to !== "string" ||
        typeof message.message !== "string")
    )
      return null;
    if (type <= 6) {
      if (message.activate || message.centralConnection) return null;
    }
    if (type === 2) {
      if (
        message.placement !== 0 &&
        message.placement !== 1 &&
        message.placement !== 2
      )
        return null;
    }
  }
  const boxes = candidate.getBoxes();
  if (!Array.isArray(boxes) || boxes.length > 0) return null;
  if (
    typeof candidate.showSequenceNumbers === "function" &&
    candidate.showSequenceNumbers()
  )
    return null;
  if (
    typeof candidate.getCreatedActors === "function" &&
    candidate.getCreatedActors().size > 0
  )
    return null;
  if (
    typeof candidate.getDestroyedActors === "function" &&
    candidate.getDestroyedActors().size > 0
  )
    return null;
  const title = candidate.getDiagramTitle();
  if (typeof title === "string" && title.trim()) return null;
  if (
    typeof candidate.getAccTitle === "function" &&
    candidate.getAccTitle().trim()
  )
    return null;
  if (
    typeof candidate.getAccDescription === "function" &&
    candidate.getAccDescription().trim()
  )
    return null;
  return {
    actors,
    messages,
    boxCount: boxes.length,
    title: typeof title === "string" ? title : "",
    sequenceNumbers:
      typeof candidate.showSequenceNumbers === "function"
        ? candidate.showSequenceNumbers()
        : false,
    created:
      typeof candidate.getCreatedActors === "function"
        ? candidate.getCreatedActors().size
        : 0,
    destroyed:
      typeof candidate.getDestroyedActors === "function"
        ? candidate.getDestroyedActors().size
        : 0,
  };
}
function parseSequenceNodes(
  data: SequenceData,
): { nodes: SequenceNode[]; actorIndex: Map<string, number> } | null {
  const actorIndex = new Map(
    data.actors.map((actor, index) => [actor.id, index] as const),
  );
  const root: SequenceNode[] = [];
  const stack: { frame: FrameNode }[] = [];
  const currentItems = () =>
    stack.length ? stack[stack.length - 1].frame.branches.at(-1)!.items : root;
  const openFrame = (frameKind: FrameNode["frameKind"], label: string) => {
    const frame: FrameNode = {
      kind: "frame",
      frameKind,
      branches: [{ label, lines: [], width: 0, items: [] }],
      coverage: [],
      left: 0,
      right: 0,
    };
    currentItems().push(frame);
    stack.push({ frame });
  };
  for (const message of data.messages) {
    const type = message.type ?? -1;
    if (type === 2) {
      const from = actorIndex.get(message.from ?? "");
      const to = actorIndex.get(message.to ?? "");
      if (from === undefined || to === undefined) return null;
      currentItems().push({
        kind: "note",
        placement: (message.placement ?? 2) as 0 | 1 | 2,
        from,
        to,
        lines: textLinesWithBreaks(message.message ?? ""),
        width: 0,
      });
      continue;
    }
    if (type >= 0 && type <= 6) {
      const from = actorIndex.get(message.from ?? "");
      const to = actorIndex.get(message.to ?? "");
      if (
        from === undefined ||
        to === undefined ||
        !message.from ||
        !message.to
      )
        return null;
      const arrow: MessageNode["arrow"] =
        type === 0 || type === 1 ? 0 : type === 3 || type === 4 ? 2 : 4;
      currentItems().push({
        kind: "message",
        from,
        to,
        lines: textLinesWithBreaks(message.message ?? ""),
        width: 0,
        arrow,
        dotted: type === 1 || type === 4 || type === 6,
      });
      continue;
    }
    const startKind = SUPPORTED_FRAME_STARTS.get(type);
    if (startKind) {
      openFrame(startKind, message.message ?? "");
      continue;
    }
    if (type === 13 || type === 20) {
      const top = stack.at(-1)?.frame;
      if (!top || top.frameKind !== (type === 13 ? "alt" : "par")) return null;
      top.branches.push({
        label: message.message ?? "",
        lines: [],
        width: 0,
        items: [],
      });
      continue;
    }
    const endKind = SUPPORTED_FRAME_ENDS.get(type);
    if (endKind) {
      const top = stack.at(-1)?.frame;
      if (!top || top.frameKind !== endKind) return null;
      stack.pop();
      continue;
    }
    return null;
  }
  if (stack.length > 0) return null;
  return { nodes: root, actorIndex };
}
function applyTextLayout(
  nodes: SequenceNode[],
  measureText: (text: string) => number,
): void {
  for (const node of nodes) {
    if (node.kind === "message") {
      node.lines = wrapLines(node.lines, MAX_ARROW_LABEL_WIDTH, measureText);
      node.width = maxLineWidth(node.lines, measureText);
    } else if (node.kind === "note") {
      node.lines = wrapLines(node.lines, NOTE_WRAP_WIDTH, measureText);
      node.width = maxLineWidth(node.lines, measureText) + NOTE_PADDING_X * 2;
    } else {
      for (const branch of node.branches) {
        const label = bracketLabel(branch.label);
        const lines = wrapLines(
          textLinesWithBreaks(label),
          FRAME_LABEL_WRAP_WIDTH,
          measureText,
        );
        branch.lines = lines;
        branch.width = maxLineWidth(lines, measureText);
        applyTextLayout(branch.items, measureText);
      }
      node.coverage = collectCoverage(node.branches);
    }
  }
}
function collectCoverage(branches: FrameBranch[]): number[] {
  const coverage = new Set<number>();
  for (const branch of branches) {
    for (const node of branch.items) {
      if (node.kind === "message" || node.kind === "note") {
        coverage.add(node.from);
        coverage.add(node.to);
      } else {
        for (const index of node.coverage) coverage.add(index);
      }
    }
  }
  return [...coverage].sort((a, b) => a - b);
}
function solveColumns(
  actors: SequenceActor[],
  nodes: SequenceNode[],
  measureText: (text: string) => number,
  lineHeight: number,
): {
  x: number[];
  half: number[];
  actorLines: string[][];
  actorHeight: number;
} {
  const measure = (text: string) => measureText(text);
  const actorLines = actors.map((actor) => {
    const explicit = textLinesWithBreaks(actor.label);
    return wrapLines(explicit, 180, measure);
  });
  const half = actors.map((_, index) => {
    const width = Math.max(
      maxLineWidth(actorLines[index], measure) + ACTOR_PADDING_X,
      ACTOR_MIN_WIDTH,
    );
    return width / 2;
  });
  const actorHeight =
    Math.max(...actorLines.map((lines) => lines.length)) * lineHeight +
    ACTOR_PADDING_Y * 2;
  const gaps = actors.slice(0, -1).map((_, index) => {
    return half[index] + half[index + 1] + ACTOR_COLUMN_GAP;
  });
  const constraints: {
    from: number;
    to: number;
    required: number;
  }[] = [];
  const addSpan = (from: number, to: number, required: number) => {
    if (from > to) [from, to] = [to, from];
    if (from !== to) constraints.push({ from, to, required });
  };
  const visit = (items: SequenceNode[]) => {
    for (const node of items) {
      if (node.kind === "message") {
        if (node.from === node.to) {
          if (node.from < actors.length - 1)
            addSpan(
              node.from,
              node.from + 1,
              SELF_LABEL_OFFSET + node.width + 10,
            );
        } else {
          addSpan(node.from, node.to, node.width + MESSAGE_LABEL_PADDING);
        }
      } else if (node.kind === "note") {
        if (node.placement === 0 && node.from > 0)
          addSpan(node.from - 1, node.from, node.width + NOTE_SIDE_GAP * 2);
        if (node.placement === 1 && node.from < actors.length - 1)
          addSpan(node.from, node.from + 1, node.width + NOTE_SIDE_GAP * 2);
        if (node.placement === 2 && node.from === node.to) {
          if (node.from > 0)
            addSpan(node.from - 1, node.from, node.width / 2 + 16);
          if (node.from < actors.length - 1)
            addSpan(node.from, node.from + 1, node.width / 2 + 16);
        }
      } else {
        const branchWidth = Math.max(
          ...node.branches.map((branch) => branch.width),
          0,
        );
        const indexes = node.coverage;
        if (indexes.length >= 2 && branchWidth > 0) {
          const min = Math.min(...indexes);
          const max = Math.max(...indexes);
          const gapIndex = Math.min(max - 1, Math.floor((min + max) / 2));
          addSpan(gapIndex, gapIndex + 1, branchWidth + 24);
        }
        for (const branch of node.branches) visit(branch.items);
      }
    }
  };
  visit(nodes);
  for (let pass = 0; pass < 8; pass += 1) {
    let changed = false;
    for (const constraint of constraints) {
      let current = 0;
      for (let i = constraint.from; i < constraint.to; i += 1)
        current += gaps[i] ?? 0;
      if (current >= constraint.required - 0.01) continue;
      const deficit = constraint.required - current;
      const count = constraint.to - constraint.from;
      for (let i = constraint.from; i < constraint.to; i += 1)
        gaps[i] = (gaps[i] ?? 0) + deficit / count;
      changed = true;
    }
    if (!changed) break;
  }
  const x = [0];
  for (let i = 0; i < gaps.length; i += 1) x.push(x[i] + gaps[i]);
  return { x, half, actorLines, actorHeight };
}
function noteLeft(node: NoteNode, x: number[]): number {
  return node.placement === 0
    ? x[node.from] - NOTE_SIDE_GAP - node.width
    : node.placement === 1
      ? x[node.from] + NOTE_SIDE_GAP
      : (x[node.from] + x[node.to]) / 2 - node.width / 2;
}
function measureFrameBounds(
  frame: FrameNode,
  x: number[],
  half: number[],
  tabWidth: (label: string) => number,
): { left: number; right: number } {
  const indexes = frame.coverage.length ? frame.coverage : x.map((_, i) => i);
  let left = Math.min(...indexes.map((index) => x[index] - half[index]));
  let right = Math.max(...indexes.map((index) => x[index] + half[index]));
  for (const branch of frame.branches) {
    for (const node of branch.items) {
      if (node.kind === "message" && node.from === node.to)
        right = Math.max(
          right,
          x[node.from] +
            Math.max(SELF_LOOP_WIDTH, SELF_LABEL_OFFSET + node.width) +
            8,
        );
      if (node.kind === "note") {
        const start = noteLeft(node, x);
        left = Math.min(left, start - 8);
        right = Math.max(right, start + node.width + 8);
      }
      if (node.kind !== "frame") continue;
      const child = measureFrameBounds(node, x, half, tabWidth);
      left = Math.min(left, child.left);
      right = Math.max(right, child.right);
    }
  }
  const longestLabel = Math.max(
    ...frame.branches.map((branch) => branch.width),
    0,
  );
  if (indexes.length === 1) {
    right = Math.max(right, x[indexes[0]] + longestLabel + 24);
  } else {
    const minWidth = tabWidth(frame.frameKind) + longestLabel + 24;
    if (right - left < minWidth) {
      const center = (left + right) / 2;
      const grow = (minWidth - (right - left)) / 2;
      left = center - grow;
      right = center + grow;
    }
  }
  frame.left = left;
  frame.right = right;
  return { left, right };
}
// Nested groups that span the same lanes share their parent's edges.
function alignFrames(frame: FrameNode) {
  for (const branch of frame.branches) {
    for (const child of branch.items) {
      if (child.kind !== "frame") continue;
      if (
        child.coverage[0] === frame.coverage[0] &&
        child.coverage.at(-1) === frame.coverage.at(-1)
      ) {
        child.left = frame.left;
        child.right = frame.right;
      }
      alignFrames(child);
    }
  }
}
interface Colors {
  actorBkg: string;
  actorBorder: string;
  actorText: string;
  actorLine: string;
  signal: string;
  signalText: string;
  labelBkg: string;
  labelBorder: string;
  labelText: string;
  loopText: string;
  noteBkg: string;
  noteBorder: string;
  noteText: string;
  line: string;
  text: string;
}
function readColor(
  variables: Record<string, unknown>,
  key: string,
  fallbackKey: string,
): string {
  const value = variables[key];
  if (typeof value === "string" && value.trim()) return value;
  const fallback = variables[fallbackKey];
  return typeof fallback === "string" && fallback.trim()
    ? fallback
    : "currentColor";
}
function readColors(
  variables: Record<string, unknown>,
  theme: "light" | "dark",
): Colors {
  const dark = theme === "dark";
  return {
    actorBkg: readColor(variables, "actorBkg", "primaryColor"),
    actorBorder: readColor(variables, "actorBorder", "lineColor"),
    actorText: readColor(variables, "actorTextColor", "textColor"),
    actorLine: readColor(variables, "actorLineColor", "lineColor"),
    signal: readColor(variables, "signalColor", "lineColor"),
    signalText: readColor(variables, "signalTextColor", "textColor"),
    labelBkg: readColor(variables, "labelBoxBkgColor", "primaryColor"),
    labelBorder: readColor(variables, "labelBoxBorderColor", "lineColor"),
    labelText: readColor(variables, "labelTextColor", "textColor"),
    loopText: readColor(variables, "loopTextColor", "textColor"),
    noteBkg: dark
      ? readColor(variables, "cScaleInv10", "sectionBkgColor")
      : readColor(variables, "noteBkgColor", "secondaryColor"),
    noteBorder: dark
      ? readColor(variables, "cScalePeer7", "sectionBkgColor")
      : readColor(variables, "noteBorderColor", "lineColor"),
    noteText: dark
      ? readColor(variables, "textColor", "actorTextColor")
      : readColor(variables, "noteTextColor", "textColor"),
    line: readColor(variables, "lineColor", "textColor"),
    text: readColor(variables, "textColor", "lineColor"),
  };
}
// The SVG is detached. Canvas resolves named Mermaid theme colors without layout.
function stylePartitions(
  root: SVGSVGElement,
  colors: Colors,
  baseColor: string,
  theme: "light" | "dark",
) {
  const groups = Array.from(root.querySelectorAll<SVGRectElement>("rect.rect"));
  if (!groups.length) return;
  const context = root.ownerDocument?.createElement("canvas").getContext("2d");
  function resolve(value: string) {
    const parsed = parseColor(value);
    if (
      parsed ||
      !context ||
      !/^([a-z]+)$/i.test(value) ||
      !CSS.supports("color", value) ||
      /^(currentcolor|inherit|initial|unset|revert)$/i.test(value)
    )
      return parsed;
    context.fillStyle = value;
    return parseColor(context.fillStyle);
  }
  const ink = resolve(colors.signalText) ?? resolve(colors.text);
  const base = resolve(baseColor) ?? resolve(colors.actorBkg);
  if (!ink || !base) return;
  const noteFill = resolve(colors.noteBkg),
    noteInk = resolve(colors.noteText);
  const notes = Array.from(root.querySelectorAll<SVGRectElement>("rect.note"));
  const attr = (r: SVGRectElement, name: string) =>
    Number(r.getAttribute(name));
  for (const rect of groups) {
    const fill = resolve(rect.style.fill || rect.getAttribute("fill") || "");
    if (!fill) continue;
    const alpha = (key: string) =>
      Number(rect.style.getPropertyValue(key) || rect.getAttribute(key) || 1);
    const hasNote = notes.some((n) =>
      ["x", "y"].every((axis, i) => {
        const size = i ? "height" : "width";
        return (
          attr(n, axis) < attr(rect, axis) + attr(rect, size) &&
          attr(rect, axis) < attr(n, axis) + attr(n, size)
        );
      }),
    );
    const paint = partitionPaint(
      fill,
      base,
      ink,
      alpha("fill-opacity") * alpha("opacity"),
      hasNote && noteFill && noteInk
        ? {
            fill: noteFill,
            ink: noteInk,
            opacity: Number(NOTE_TONES[theme].fill),
          }
        : undefined,
    );
    if (!paint) continue;
    rect.style.setProperty("fill", paint.fill, "important");
    rect.style.setProperty("stroke", paint.stroke, "important");
    rect.style.strokeWidth = "1";
    rect.style.strokeOpacity = "0.7";
  }
}

const lifelineOpacity = { dark: "0.46", light: "0.5" };
const messageWidth = "1.35";

function styleFrames(root: SVGSVGElement, colors: Colors) {
  // Mermaid puts the four sides and all separators in the same group.
  // Limit geometry checks to siblings so nested frames keep their own borders.
  const groups = new Map<Element, SVGLineElement[]>();
  for (const line of Array.from(
    root.querySelectorAll<SVGLineElement>("line.loopLine"),
  )) {
    const group = line.parentElement;
    if (!group) continue;
    const lines = groups.get(group) ?? [];
    lines.push(line);
    groups.set(group, lines);
  }
  for (const lines of groups.values()) {
    const ys = lines.flatMap((line) => [
      Number(line.getAttribute("y1")),
      Number(line.getAttribute("y2")),
    ]);
    const top = Math.min(...ys),
      bottom = Math.max(...ys);
    for (const line of lines) {
      const y = Number(line.getAttribute("y1"));
      const divider =
        y === Number(line.getAttribute("y2")) && y > top && y < bottom;
      line.style.strokeWidth = "1";
      line.style.strokeDasharray = divider ? "4 4" : "none";
      line.style.strokeOpacity = divider ? "0.55" : "0.6";
    }
  }
  for (const box of Array.from(
    root.querySelectorAll<SVGElement>(".labelBox"),
  )) {
    box.style.setProperty("fill", colors.labelBkg, "important");
    box.style.strokeWidth = "1";
    box.style.strokeOpacity = "0.75";
  }
}

function styleNativeMessages(root: SVGSVGElement, base: string) {
  const partitions = Array.from(
    root.querySelectorAll<SVGRectElement>("rect.rect"),
  ).reverse();
  for (const text of Array.from(
    root.querySelectorAll<SVGTextElement>("text.messageText, text.loopText"),
  )) {
    // Paint a small knockout behind glyphs where dashed lifelines cross them.
    const x = Number(text.getAttribute("x")),
      y = Number(text.getAttribute("y"));
    const group = partitions.find((r) => {
      const left = Number(r.getAttribute("x")),
        top = Number(r.getAttribute("y"));
      return (
        x >= left &&
        x <= left + Number(r.getAttribute("width")) &&
        y >= top &&
        y <= top + Number(r.getAttribute("height"))
      );
    });
    text.style.paintOrder = "stroke fill";
    text.style.stroke =
      group?.style.fill || group?.getAttribute("fill") || base;
    text.style.strokeWidth = "2";
    text.style.strokeLinejoin = "round";
  }
  for (const line of Array.from(
    root.querySelectorAll<SVGElement>(".messageLine0, .messageLine1"),
  )) {
    line.style.strokeWidth = messageWidth;
  }
  for (const actor of Array.from(
    root.querySelectorAll<SVGElement>("text.actor"),
  )) {
    actor.style.fontWeight = "500";
  }
}

export function styleNativeSequence(
  root: SVGSVGElement,
  theme: "dark" | "light",
  variables: Record<string, unknown>,
) {
  const colors = readColors(variables, theme);
  const tone = NOTE_TONES[theme];
  const base = readColor(variables, "background", "actorBkg");
  stylePartitions(root, colors, base, theme);
  styleFrames(root, colors);
  styleNativeMessages(root, base);
  for (const line of Array.from(
    root.querySelectorAll<SVGElement>(".actor-line"),
  )) {
    line.style.strokeDasharray = "3 4";
    line.style.strokeOpacity = lifelineOpacity[theme];
    line.style.strokeWidth = "1.1";
  }
  for (const rect of Array.from(
    root.querySelectorAll<SVGElement>("rect.note"),
  )) {
    rect.style.setProperty("fill", colors.noteBkg, "important");
    rect.style.setProperty("stroke", colors.noteBorder, "important");
    rect.style.fillOpacity = tone.fill;
    rect.style.strokeOpacity = tone.stroke;
  }
  for (const text of Array.from(
    root.querySelectorAll<SVGElement>(".noteText, .noteText > tspan"),
  )) {
    text.style.setProperty("fill", colors.noteText, "important");
  }
}
function formatNumber(value: number): string {
  return Number.isInteger(value) ? String(value) : value.toFixed(2);
}
function textElement(
  lines: string[],
  x: number,
  top: number,
  lineHeight: number,
  baseline: number,
  anchor: "start" | "middle" | "end",
  className: string,
  fill: string,
): string {
  return lines
    .map(
      (line, index) =>
        `<text class="${className}" x="${formatNumber(x)}" y="${formatNumber(
          top + index * lineHeight + baseline,
        )}" text-anchor="${anchor}" fill="${fill}"${className === "actorText" ? ' font-weight="500"' : ""}>${escapeXml(line)}</text>`,
    )
    .join("");
}
function arrowHead(
  x: number,
  y: number,
  direction: number,
  arrow: MessageNode["arrow"],
  color: string,
): string {
  if (arrow === 2) {
    const dx = direction * 7;
    return `<path class="messageArrow" d="M ${formatNumber(
      x - dx,
    )} ${formatNumber(y - 4)} L ${formatNumber(x + dx)} ${formatNumber(
      y + 4,
    )} M ${formatNumber(x - dx)} ${formatNumber(y + 4)} L ${formatNumber(
      x + dx,
    )} ${formatNumber(y - 4)}" fill="none" stroke="${color}" stroke-width="1.2"/>`;
  }
  const dx = direction * 8;
  if (arrow === 4)
    return `<path class="messageArrow" d="M ${formatNumber(
      x - dx,
    )} ${formatNumber(y - 4)} L ${formatNumber(x)} ${formatNumber(
      y,
    )} L ${formatNumber(x - dx)} ${formatNumber(
      y + 4,
    )}" fill="none" stroke="${color}" stroke-width="1.2"/>`;
  return `<path class="messageArrow" d="M ${formatNumber(
    x - dx,
  )} ${formatNumber(y - 4)} L ${formatNumber(x)} ${formatNumber(
    y,
  )} L ${formatNumber(x - dx)} ${formatNumber(
    y + 4,
  )} Z" fill="${color}" stroke="${color}" stroke-width="1"/>`;
}
function frameLabelX(
  frame: FrameNode,
  width: number,
  x: number[],
  minLeft: number,
): number {
  const center = (frame.left + frame.right) / 2;
  if (width <= 0) return center;
  const active = x.filter(
    (column) => column >= frame.left && column <= frame.right,
  );
  const candidates = [center];
  for (let i = 0; i < active.length - 1; i += 1)
    candidates.push((active[i] + active[i + 1]) / 2);
  if (active.length > 0) {
    candidates.push((frame.left + active[0]) / 2);
    candidates.push((active.at(-1)! + frame.right) / 2);
  }
  candidates.sort((a, b) => Math.abs(a - center) - Math.abs(b - center));
  for (const candidate of candidates) {
    const left = candidate - width / 2;
    const right = candidate + width / 2;
    if (left < minLeft || right > frame.right - 4) continue;
    if (active.every((column) => column < left - 6 || column > right + 6))
      return candidate;
  }
  return Math.max(
    minLeft + width / 2,
    Math.min(center, frame.right - width / 2 - 4),
  );
}
export function renderSequenceDiagram(
  data: SequenceData,
  options: SequenceRenderOptions,
): string | null {
  const parsed = parseSequenceNodes(data);
  if (!parsed) return null;
  const fontSize = options.fontSize ?? 16;
  const lineHeight = Math.ceil(fontSize * LINE_HEIGHT_RATIO);
  const baseline = (lineHeight - fontSize) / 2 + fontSize * 0.8;
  const fontFamily =
    options.fontFamily && options.fontFamily.trim()
      ? options.fontFamily
      : "sans-serif";
  const measureText = (text: string) =>
    measureWithFallback(text, fontSize, fontFamily, options.measureText);
  applyTextLayout(parsed.nodes, measureText);
  const { actors } = data;
  const columns = solveColumns(actors, parsed.nodes, measureText, lineHeight);
  const tabWidth = (label: string) =>
    measureText(label) + FRAME_TAB_PADDING_X * 2;
  for (const node of parsed.nodes)
    if (node.kind === "frame") {
      measureFrameBounds(node, columns.x, columns.half, tabWidth);
      alignFrames(node);
    }
  const theme = options.theme ?? "light";
  const colors = readColors(options.themeVariables, theme);
  const noteTone = NOTE_TONES[theme];
  let minX = Math.min(...columns.x.map((x, index) => x - columns.half[index]));
  let maxX = Math.max(...columns.x.map((x, index) => x + columns.half[index]));
  const expand = (left: number, right: number) => {
    minX = Math.min(minX, left);
    maxX = Math.max(maxX, right);
  };
  const frameLayers: string[] = [];
  const messageLayers: string[] = [];
  const noteLayers: string[] = [];
  // Keep the original label positions and break only the lines behind them.
  const lifelineGaps = columns.x.map((): [number, number][] => []);
  function avoidLines(
    left: number,
    right: number,
    top: number,
    bottom: number,
  ) {
    columns.x.forEach((x, index) => {
      if (x >= left && x <= right) lifelineGaps[index].push([top, bottom]);
    });
  }
  const layout = (items: SequenceNode[], cursor: number): number => {
    for (const node of items) {
      if (node.kind === "message") {
        const textTop = cursor;
        const linesHeight = node.lines.length * lineHeight;
        if (node.from === node.to) {
          const column = columns.x[node.from];
          const loopTop = textTop + linesHeight + 2;
          const loopBottom = loopTop + SELF_LOOP_HEIGHT;
          const textWidth = node.width;
          expand(
            column,
            Math.max(
              column + SELF_LOOP_WIDTH,
              column + SELF_LABEL_OFFSET + textWidth,
            ),
          );
          messageLayers.push(
            textElement(
              node.lines,
              column + SELF_LABEL_OFFSET,
              textTop,
              lineHeight,
              baseline,
              "start",
              "messageText",
              colors.signalText,
            ),
            `<path class="messageLine${node.dotted ? " dotted" : ""}" d="M ${formatNumber(
              column,
            )} ${formatNumber(loopTop)} L ${formatNumber(
              column + SELF_LOOP_WIDTH,
            )} ${formatNumber(loopTop)} L ${formatNumber(
              column + SELF_LOOP_WIDTH,
            )} ${formatNumber(loopBottom)} L ${formatNumber(column)} ${formatNumber(
              loopBottom,
            )}" fill="none" stroke="${colors.signal}" stroke-width="${messageWidth}"${
              node.dotted ? ' stroke-dasharray="4 4"' : ""
            }/>`,
            arrowHead(column, loopBottom, -1, node.arrow, colors.signal),
          );
          cursor = loopBottom + MESSAGE_GAP_AFTER;
        } else {
          const fromX = columns.x[node.from];
          const toX = columns.x[node.to];
          const direction = toX >= fromX ? 1 : -1;
          const arrowY = textTop + linesHeight + MESSAGE_LABEL_TO_LINE;
          const center = (fromX + toX) / 2;
          const endX = toX - direction * 6;
          if (Math.abs(node.to - node.from) > 1)
            avoidLines(
              center - node.width / 2 - 2,
              center + node.width / 2 + 2,
              textTop,
              textTop + linesHeight,
            );
          expand(center - node.width / 2, center + node.width / 2);
          messageLayers.push(
            textElement(
              node.lines,
              center,
              textTop,
              lineHeight,
              baseline,
              "middle",
              "messageText",
              colors.signalText,
            ),
            `<path class="messageLine${node.dotted ? " dotted" : ""}" d="M ${formatNumber(
              fromX,
            )} ${formatNumber(arrowY)} L ${formatNumber(endX)} ${formatNumber(
              arrowY,
            )}" fill="none" stroke="${colors.signal}" stroke-width="${messageWidth}"${
              node.dotted ? ' stroke-dasharray="4 4"' : ""
            }/>`,
            arrowHead(toX, arrowY, direction, node.arrow, colors.signal),
          );
          cursor = arrowY + MESSAGE_GAP_AFTER;
        }
      } else if (node.kind === "note") {
        const boxHeight = node.lines.length * lineHeight + NOTE_PADDING_Y * 2;
        const left = noteLeft(node, columns.x);
        expand(left, left + node.width);
        avoidLines(left, left + node.width, cursor, cursor + boxHeight);
        noteLayers.push(
          `<rect class="note" x="${formatNumber(left)}" y="${formatNumber(
            cursor,
          )}" width="${formatNumber(node.width)}" height="${formatNumber(
            boxHeight,
          )}" rx="2" fill="${colors.noteBkg}" fill-opacity="${
            noteTone.fill
          }" stroke="${colors.noteBorder}" stroke-opacity="${
            noteTone.stroke
          }" stroke-width="1"/>`,
          textElement(
            node.lines,
            left + node.width / 2,
            cursor + NOTE_PADDING_Y,
            lineHeight,
            baseline,
            "middle",
            "noteText",
            colors.noteText,
          ),
        );
        cursor += boxHeight + NOTE_AFTER;
      } else {
        expand(node.left, node.right);
        const frameTop = cursor;
        const tabHeight = lineHeight + 2;
        const kindTextWidth = tabWidth(node.frameKind);
        const headerTop = (lines: string[]) =>
          Math.max(tabHeight, lines.length * lineHeight + 2);
        for (
          let branchIndex = 0;
          branchIndex < node.branches.length;
          branchIndex += 1
        ) {
          const branch = node.branches[branchIndex];
          if (branchIndex > 0) {
            messageLayers.push(
              `<path class="loopLine" d="M ${formatNumber(
                node.left,
              )} ${formatNumber(cursor)} L ${formatNumber(
                node.right,
              )} ${formatNumber(cursor)}" fill="none" stroke="${
                colors.line
              }" stroke-width="1" stroke-dasharray="4 4" stroke-opacity="0.55"/>`,
            );
          }
          const headerHeight =
            branchIndex === 0
              ? headerTop(branch.lines) + FRAME_HEADER_TOP
              : headerTop(branch.lines) + 2;
          const labelTop =
            branchIndex === 0 ? frameTop + FRAME_HEADER_TOP : cursor + 2;
          const center = frameLabelX(
            node,
            branch.width,
            columns.x,
            node.left + kindTextWidth + 6,
          );
          if (branch.width > 0)
            avoidLines(
              center - branch.width / 2 - 2,
              center + branch.width / 2 + 2,
              labelTop,
              labelTop + branch.lines.length * lineHeight,
            );
          if (branch.lines.length > 0)
            frameLayers.push(
              textElement(
                branch.lines,
                center,
                labelTop,
                lineHeight,
                baseline,
                "middle",
                branchIndex === 0 ? "loopText" : "sectionTitle",
                colors.loopText,
              ),
            );
          cursor = (branchIndex === 0 ? frameTop : cursor) + headerHeight;
          cursor = layout(branch.items, cursor);
        }
        const frameBottom = cursor + FRAME_PADDING_BOTTOM;
        frameLayers.push(
          `<rect class="loopLine" x="${formatNumber(node.left)}" y="${formatNumber(
            frameTop,
          )}" width="${formatNumber(node.right - node.left)}" height="${formatNumber(
            frameBottom - frameTop,
          )}" rx="2" fill="none" stroke="${colors.line}" stroke-width="1" stroke-opacity="0.6"/>`,
        );
        frameLayers.push(
          `<rect class="labelBox" x="${formatNumber(node.left)}" y="${formatNumber(
            frameTop,
          )}" width="${formatNumber(kindTextWidth)}" height="${formatNumber(
            tabHeight,
          )}" rx="2" fill="${colors.labelBkg}" stroke="${
            colors.labelBorder
          }" stroke-opacity="0.75" stroke-width="1"/>`,
        );
        frameLayers.push(
          textElement(
            [node.frameKind],
            node.left + kindTextWidth / 2,
            frameTop + (tabHeight - lineHeight) / 2,
            lineHeight,
            baseline,
            "middle",
            "labelText",
            colors.labelText,
          ),
        );
        cursor = frameBottom + FRAME_GAP_AFTER;
      }
    }
    return cursor;
  };
  const contentTop = columns.actorHeight + ACTOR_TO_CONTENT_GAP;
  const contentBottom = layout(parsed.nodes, contentTop);
  const bottomBoxTop = contentBottom + CONTENT_TO_ACTOR_GAP;
  const height = bottomBoxTop + columns.actorHeight + VERTICAL_PADDING * 2;
  const offsetX = HORIZONTAL_PADDING - minX;
  const width = Math.ceil(maxX - minX + HORIZONTAL_PADDING * 2);
  const actorBox = (index: number, top: number, className: string): string => {
    const boxLeft = columns.x[index] - columns.half[index];
    return (
      `<rect class="actor ${className}" x="${formatNumber(
        boxLeft,
      )}" y="${formatNumber(top)}" width="${formatNumber(
        columns.half[index] * 2,
      )}" height="${formatNumber(columns.actorHeight)}" rx="5" fill="${
        colors.actorBkg
      }" stroke="${colors.actorBorder}" stroke-width="1"/>` +
      textElement(
        columns.actorLines[index],
        columns.x[index],
        top +
          (columns.actorHeight -
            columns.actorLines[index].length * lineHeight) /
            2,
        lineHeight,
        baseline,
        "middle",
        "actorText",
        colors.actorText,
      )
    );
  };
  const lifeLines = columns.x
    .map((column, index) => {
      const x = formatNumber(column);
      let path = `M ${x} ${formatNumber(columns.actorHeight)}`;
      for (const [top, bottom] of lifelineGaps[index])
        path += ` L ${x} ${formatNumber(top)} M ${x} ${formatNumber(bottom)}`;
      path += ` L ${x} ${formatNumber(bottomBoxTop)}`;
      return `<path class="actor-line" d="${path}" fill="none" stroke="${colors.actorLine}" stroke-width="1.1" stroke-dasharray="3 4" stroke-opacity="${lifelineOpacity[theme]}"/>`;
    })
    .join("");
  const topActors = actors
    .map((_, index) => actorBox(index, 0, "actor-top"))
    .join("");
  const bottomActors = actors
    .map((_, index) => actorBox(index, bottomBoxTop, "actor-bottom"))
    .join("");
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${width} ${height}" width="${width}" height="${height}" role="graphics-document document" aria-roledescription="sequence" font-family="${escapeXml(
    fontFamily,
  )}" font-size="${fontSize}"><g transform="translate(${formatNumber(
    offsetX,
  )} ${VERTICAL_PADDING})">${lifeLines}${topActors}${bottomActors}${frameLayers.join(
    "",
  )}${noteLayers.join("")}${messageLayers.join("")}</g></svg>`;
}
