import MarkdownIt, { type Token } from "markdown-it";
import taskLists from "markdown-it-task-lists";
import createDOMPurify from "dompurify";
import { highlightCode } from "./highlight";
import type { Theme } from "./highlight";
import { prepareTables } from "./tables";
import { BoundedTextCache } from "../bounded-text-cache";

type PreviewEnv = { mermaidSources?: string[] };
export type PreviewBlock = {
  key: string;
  html: string;
  mermaidSource?: string;
};
export interface MarkdownPreview {
  render(text: string): string;
  renderAsync(text: string, theme: Theme): Promise<string>;
  renderBlocks(
    text: string,
    theme: Theme,
    isCurrent?: () => boolean,
  ): Promise<PreviewBlock[] | null>;
  releaseMemory(): void;
}

const sanitizeOptions = {
  USE_PROFILES: { html: true },
  ALLOW_DATA_ATTR: false,
  ADD_ATTR: [
    "class",
    "data-image-address",
    "data-image-alt",
    "data-src",
    "data-idx",
    "data-line",
    "data-lang",
  ],
  FORBID_ATTR: [
    "style",
    "srcset",
    "poster",
    "background",
    "ping",
    "action",
    "formaction",
  ],
  ALLOWED_URI_REGEXP:
    /^(?:(?:(?:f|ht)tps?|mailto|tel|callto|sms|cid|xmpp|matrix|devbar):|[^a-z]|[a-z+.-]+(?:[^a-z+.:-]|$))/i,
  FORBID_TAGS: [
    "style",
    "script",
    "iframe",
    "object",
    "embed",
    "link",
    "meta",
    "base",
    "form",
    "video",
    "audio",
    "source",
  ],
};

function topLevelGroups(tokens: Token[]) {
  const groups: Token[][] = [];
  let index = 0;
  while (index < tokens.length) {
    const start = index;
    const first = tokens[index];
    index += 1;
    if (first.level === 0 && first.nesting === 1) {
      let depth = 1;
      while (index < tokens.length && depth > 0) {
        depth += tokens[index].nesting ?? 0;
        index += 1;
      }
    }
    groups.push(tokens.slice(start, index));
  }
  return groups;
}

// Reparse the complete isolated paragraph so inline syntax spanning lines
// stays intact. Structural changes and document-wide references need a full pass.
type Paragraph = { start: number; end: number; index: number };
export function createBlockParser(md: MarkdownIt) {
  function render(group: Token[]) {
    const env: PreviewEnv = { mermaidSources: [] };
    const raw = md.renderer.render(group, md.options, env);
    const sources = env.mermaidSources ?? [];
    return { raw, sources, mermaidSource: sources[0] };
  }
  let previous:
    | {
        lines: string[];
        paragraphs: Map<number, Paragraph>;
        blocks: ReturnType<typeof render>[];
      }
    | undefined;
  function parse(text: string) {
    const lines = text.split("\n");
    if (previous && lines.length === previous.lines.length) {
      const changed = new Set<Paragraph>();
      for (let i = 0; i < lines.length; i++) {
        if (lines[i] === previous.lines[i]) continue;
        const paragraph = previous.paragraphs.get(i);
        if (!paragraph || !/^\p{L}/u.test(lines[i]) || /[<\r\0]/.test(lines[i]))
          return full(text, lines);
        changed.add(paragraph);
      }
      if (!changed.size) return previous.blocks;
      const blocks = previous.blocks.slice();
      for (const { start, end, index } of changed) {
        const env: Record<string, unknown> = {};
        const tokens = md.parse(lines.slice(start, end).join("\n"), env);
        if (
          env.references ||
          tokens.length !== 3 ||
          tokens[0].type !== "paragraph_open"
        )
          return full(text, lines);
        blocks[index] = render(tokens);
      }
      previous = { ...previous, lines, blocks };
      return blocks;
    }
    return full(text, lines);
  }
  function full(text: string, lines: string[]) {
    const env: Record<string, unknown> = {};
    const tokens = md.parse(text, env);
    // Raw HTML can open a container in one block and close it several blocks
    // later. Let the HTML parser balance the complete fragment before sanitizing.
    const hasHTML = tokens.some((token) => token.type === "html_block");
    const groups = hasHTML ? [tokens] : topLevelGroups(tokens);
    const blocks = groups.map(render);
    const paragraphs = new Map<number, Paragraph>();
    if (!hasHTML && !env.references && !text.includes("\r")) {
      groups.forEach(([first], index) => {
        if (first.type !== "paragraph_open" || !first.map) return;
        const [start, end] = first.map;
        if (lines[start - 1] || lines[end]) return;
        const paragraph = { start, end, index };
        for (let i = start; i < end; i++) paragraphs.set(i, paragraph);
      });
    }
    previous = { lines, paragraphs, blocks };
    return blocks;
  }
  return {
    parse,
    clear() {
      previous = undefined;
    },
  };
}

export function createMarkdownPreview(
  doc: Document = document,
): MarkdownPreview {
  const md = new MarkdownIt({
    html: true,
    linkify: false,
    typographer: false,
    breaks: false,
  }).use(taskLists);
  const purifier = createDOMPurify(doc.defaultView!);
  const blockCache = new BoundedTextCache(256, 16 * 1024 * 1024);
  // The active preview already holds these strings. Keep references only for
  // its last completed render so long documents cannot churn the FIFO on edits.
  let active: { theme: Theme; html: Map<string, string> } | undefined;
  const pendingBlocks = new Map<string, Promise<string>>();
  let memoryGeneration = 0;
  let lastText: string | undefined,
    lastHTML = "";
  md.renderer.rules.fence = (tokens, index, _options, env) => {
    const token = tokens[index];
    const escaped = md.utils.escapeHtml(token.content);
    const language = token.info.trim().split(/\s/, 1)[0];
    if (language === "mermaid") {
      const previewEnv = env as PreviewEnv;
      const sources = (previewEnv.mermaidSources ??= []);
      sources.push(token.content);
      return `<div class="mmd" data-src="${escaped}" data-idx="${sources.length - 1}"></div>\n`;
    }
    return `<pre class="code plain" data-lang="${md.utils.escapeHtml(language)}"><code>${escaped}</code></pre>\n`;
  };
  function sanitize(rawHTML: string, sources: string[]): string {
    const template = doc.createElement("template");
    template.innerHTML = rawHTML;
    prepareTables(template.content);
    for (const image of Array.from(template.content.querySelectorAll("img"))) {
      const address = image.getAttribute("src") ?? "";
      image.removeAttribute("srcset");
      if (!/^(?:devbar:|data:)/i.test(address.trim())) {
        const placeholder = doc.createElement("span");
        placeholder.className = "external-image";
        placeholder.dataset.imageAddress = address;
        placeholder.dataset.imageAlt = image.alt;
        const label = doc.createElement("span");
        label.textContent = /^https?:\/\//i.test(address)
          ? "外部图片未加载"
          : "本地图片未加载";
        const url = doc.createElement("span");
        url.className = "image-address";
        url.textContent = address;
        placeholder.append(label, url);
        image.replaceWith(placeholder);
      }
    }
    for (const element of Array.from(
      template.content.querySelectorAll("[src]"),
    )) {
      if (element.tagName !== "IMG") element.removeAttribute("src");
    }
    // Preserve table alignment through classes; arbitrary CSS could issue network requests.
    for (const element of Array.from(
      template.content.querySelectorAll("[style]"),
    ))
      element.removeAttribute("style");
    const html = purifier.sanitize(template.innerHTML, sanitizeOptions);
    // Sanitizers trim attribute whitespace. Restore only our inert fence source
    // strings so diagram whitespace is preserved for the later renderer.
    const clean = doc.createElement("template");
    clean.innerHTML = html;
    for (const placeholder of Array.from(
      clean.content.querySelectorAll("div.mmd[data-idx]"),
    )) {
      const index = Number(placeholder.getAttribute("data-idx"));
      if (Number.isInteger(index) && sources[index] !== undefined)
        placeholder.setAttribute("data-src", sources[index]);
    }
    return clean.innerHTML;
  }
  async function highlightPlainBlocks(
    html: string,
    theme: Theme,
  ): Promise<string> {
    if (!html.includes('class="code plain"')) return html;
    const fragment = doc.createElement("template");
    fragment.innerHTML = html;
    const blocks = Array.from(
      fragment.content.querySelectorAll("pre.code.plain[data-lang]"),
    );
    if (blocks.length === 0) return html;
    const highlighted = await Promise.all(
      blocks.map(async (pre) => {
        const html = await highlightCode(
          pre.querySelector("code")?.textContent ?? "",
          pre.getAttribute("data-lang") ?? "",
          theme,
        );
        const template = doc.createElement("template");
        template.innerHTML = html;
        return template.content;
      }),
    );
    blocks.forEach((pre, index) => pre.replaceWith(highlighted[index]));
    return fragment.innerHTML;
  }
  function render(text: string): string {
    if (text === lastText) return lastHTML;
    const env: PreviewEnv = {};
    const raw = md.render(text, env);
    lastHTML = sanitize(raw, env.mermaidSources ?? []);
    lastText = text;
    return lastHTML;
  }
  async function renderAsync(text: string, theme: Theme): Promise<string> {
    return highlightPlainBlocks(render(text), theme);
  }
  const parseBlocks = createBlockParser(md);
  async function renderBlocks(
    text: string,
    theme: Theme,
    isCurrent: () => boolean = () => true,
  ): Promise<PreviewBlock[] | null> {
    const rawBlocks = parseBlocks.parse(text);
    if (!isCurrent()) return null;
    const generation = memoryGeneration;
    const ready: (PreviewBlock | undefined)[] = new Array(rawBlocks.length);
    const pending: Promise<void>[] = [];
    rawBlocks.forEach((block, index) => {
      const cacheKey = `${theme}\0${block.raw}`;
      const hit =
        (active?.theme === theme ? active.html.get(block.raw) : undefined) ??
        blockCache.get(cacheKey);
      if (hit !== undefined) {
        ready[index] = {
          key: block.raw,
          html: hit,
          mermaidSource: block.mermaidSource,
        };
        return;
      }
      pending.push(
        (async () => {
          let work = pendingBlocks.get(cacheKey);
          if (!work) {
            work = (async () => {
              const clean = sanitize(block.raw, block.sources);
              const final = await highlightPlainBlocks(clean, theme);
              if (generation === memoryGeneration) {
                blockCache.set(cacheKey, final);
                pendingBlocks.delete(cacheKey);
              }
              return final;
            })();
            pendingBlocks.set(cacheKey, work);
            void work.catch(() => {
              if (pendingBlocks.get(cacheKey) === work)
                pendingBlocks.delete(cacheKey);
            });
          }
          const html = await work;
          ready[index] = {
            key: block.raw,
            html,
            mermaidSource: block.mermaidSource,
          };
        })(),
      );
    });
    if (pending.length > 0) await Promise.all(pending);
    if (!isCurrent()) return null;
    const blocks = ready as PreviewBlock[];
    if (generation === memoryGeneration) {
      active = {
        theme,
        html: new Map(blocks.map((block) => [block.key, block.html])),
      };
    }
    return blocks;
  }
  function releaseMemory(): void {
    active = undefined;
    parseBlocks.clear();
    memoryGeneration += 1;
    blockCache.clear();
    pendingBlocks.clear();
    lastText = undefined;
    lastHTML = "";
  }
  return { render, renderAsync, renderBlocks, releaseMemory };
}
/** Preview links are handled by the host so the WebView stays on the document. */
export function bindPreviewLinks(
  root: HTMLElement,
  onOpenLink: (url: string) => void = () => {},
  onLinkMenu: () => void = () => {},
): () => void {
  const link = (event: MouseEvent) => {
    const target =
      event.target instanceof Element ? event.target.closest("a[href]") : null;
    return target && root.contains(target) ? target : null;
  };
  const click = (event: MouseEvent) => {
    const target = link(event);
    if (!target) return;
    event.preventDefault();
    const href = target.getAttribute("href") ?? "";
    if (event.type !== "click" || event.button !== 0 || !href) return;
    if (
      /^https?:\/\//i.test(href) ||
      !/^(?:[a-z][a-z\d+.-]*:|[/#])/i.test(href)
    ) {
      onOpenLink(href);
    }
  };
  const contextMenu = (event: MouseEvent) => {
    if (link(event)) onLinkMenu();
  };
  root.addEventListener("contextmenu", contextMenu);
  root.addEventListener("click", click);
  root.addEventListener("auxclick", click);
  return () => {
    root.removeEventListener("click", click);
    root.removeEventListener("auxclick", click);
    root.removeEventListener("contextmenu", contextMenu);
  };
}
