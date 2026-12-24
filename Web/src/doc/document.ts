import { localImage } from "./local-image";
import { installReadOnlyScrollbars } from "../styles/readonly-scroll";
import { createMarkdownPreview } from "./preview";
import type { MarkdownPreview, PreviewBlock } from "./preview";
import { fitMermaidElements, renderMermaidElements } from "./mermaid";
import { highlightCode, type Theme } from "./highlight";
import type { DocMode } from "./mode";
const revisions = new WeakMap<HTMLElement, number>();
const previews = new WeakMap<Document, MarkdownPreview>();
type BlockState = PreviewBlock & {
  nodes: Node[];
  decorations?: HTMLElement[];
  missing?: HTMLElement[];
  retryAt?: number;
};
type RootState = {
  theme: Theme;
  mode: DocMode;
  documentId: string | null | undefined;
  blocks: BlockState[];
};
const rootStates = new WeakMap<HTMLElement, RootState>();
type RenderOptions = {
  theme: Theme;
  mode: DocMode;
  documentId?: string | null;
  onMounted?: () => Promise<void>;
  isActive?: () => boolean;
  loadImage?: (address: string) => Promise<string | undefined>;
};
function blockNodes(doc: Document, html: string): Node[] {
  const template = doc.createElement("template");
  template.innerHTML = html;
  return Array.from(template.content.childNodes);
}
async function loadLocalImages(
  block: BlockState,
  load: NonNullable<RenderOptions["loadImage"]>,
  isCurrent: () => boolean,
) {
  const pending = block.missing ?? [];
  const failed: HTMLElement[] = [];
  for (let start = 0; start < pending.length && isCurrent(); start += 4) {
    await Promise.all(
      pending.slice(start, start + 4).map(async (placeholder) => {
        const address = placeholder.dataset.imageAddress?.trim() ?? "";
        if (!address || /^(?:[a-z][a-z0-9+.-]*:|\/)/i.test(address)) return;
        try {
          const source = await load(address);
          if (!isCurrent()) return;
          if (!source?.startsWith("data:image/")) {
            failed.push(placeholder);
            return;
          }
          const image = localImage(placeholder, source);
          await image.decode();
          if (!isCurrent()) return;
          placeholder.replaceWith(image);
          const index = block.nodes.indexOf(placeholder);
          if (index !== -1) block.nodes[index] = image;
        } catch {
          failed.push(placeholder);
        }
      }),
    );
  }
  if (isCurrent()) {
    block.missing = failed.length ? failed : undefined;
    // Allow an immediate retry on the next edit, then throttle persistent failures.
    block.retryAt = block.retryAt === undefined ? 0 : performance.now() + 2000;
  }
}
function buildBlock(
  root: HTMLElement,
  block: PreviewBlock,
  options: RenderOptions,
): BlockState {
  const doc = root.ownerDocument;
  const host = doc.createElement("div");
  host.append(...blockNodes(doc, block.html));
  const result: BlockState = { ...block, nodes: Array.from(host.childNodes) };
  const selector = "pre.code.plain[data-lang], .mmd[data-src]";
  if (host.querySelector(selector))
    result.decorations = Array.from(
      host.querySelectorAll<HTMLElement>(selector),
    );
  if (options.loadImage && host.querySelector("[data-image-address]"))
    result.missing = Array.from(
      host.querySelectorAll<HTMLElement>("[data-image-address]"),
    );
  return result;
}

// An edit can retain a block while its first render is still in flight.
// Keep unfinished work on the block so the next revision can resume it.
async function hydrate(
  root: HTMLElement,
  blocks: BlockState[],
  options: RenderOptions,
  isCurrent: () => boolean,
) {
  let slice = performance.now();
  let diagrams = false;
  for (const block of blocks) {
    if (!isCurrent()) return;
    const queue = block.decorations;
    while (queue?.length) {
      if (performance.now() - slice >= 12) {
        await new Promise((resolve) => setTimeout(resolve, 0));
        slice = performance.now();
      }
      if (!isCurrent()) return;
      const element = queue[0];
      if (element.matches("pre")) {
        const html = await highlightCode(
          element.querySelector("code")?.textContent ?? "",
          element.dataset.lang ?? "",
          options.theme,
        );
        if (!isCurrent()) return;
        const nodes = blockNodes(root.ownerDocument, html);
        const index = block.nodes.indexOf(element);
        element.replaceWith(...nodes);
        if (index !== -1) block.nodes.splice(index, 1, ...nodes);
      } else {
        await renderMermaidElements(root, options.theme, () => !isCurrent(), [
          element,
        ]);
        if (!isCurrent()) return;
        diagrams = true;
      }
      queue.shift();
    }
    if (
      options.loadImage &&
      block.missing &&
      (block.retryAt ?? 0) <= performance.now()
    )
      await loadLocalImages(block, options.loadImage, isCurrent);
  }
  if (diagrams && isCurrent()) fitMermaidElements(root);
}
async function renderIncremental(
  root: HTMLElement,
  text: string,
  options: RenderOptions,
  preview: MarkdownPreview,
  revision: number,
): Promise<void> {
  const isCurrent = () =>
    revisions.get(root) === revision && options.isActive?.() !== false;
  const previous = rootStates.get(root);
  const validPrevious =
    previous &&
    previous.theme === options.theme &&
    previous.mode === options.mode &&
    previous.documentId === options.documentId &&
    previous.blocks.every((block) =>
      block.nodes.every((node) => node.parentNode === root),
    );
  const replacingAll = !validPrevious;
  const oldBlocks = validPrevious ? previous.blocks : [];
  const blocks = await preview.renderBlocks(text, options.theme, isCurrent);
  if (!blocks || !isCurrent()) return;
  let prefix = 0;
  while (
    prefix < oldBlocks.length &&
    prefix < blocks.length &&
    oldBlocks[prefix].key === blocks[prefix].key
  )
    prefix += 1;
  let oldEnd = oldBlocks.length - 1;
  let newEnd = blocks.length - 1;
  while (
    oldEnd >= prefix &&
    newEnd >= prefix &&
    oldBlocks[oldEnd].key === blocks[newEnd].key
  ) {
    oldEnd -= 1;
    newEnd -= 1;
  }
  // Match in document order so equal paragraphs never share a DOM node.
  const available = new Map<string, number[]>();
  for (let i = oldEnd; i >= prefix; i--) {
    const key = oldBlocks[i].key;
    const indexes = available.get(key) ?? [];
    indexes.push(i);
    available.set(key, indexes);
  }
  const retained = new Set<BlockState>();
  let last = prefix - 1;
  const newMiddle: BlockState[] = [];
  for (let index = prefix; index <= newEnd; index += 1) {
    const indexes = available.get(blocks[index].key);
    while (indexes?.length && indexes.at(-1)! <= last) indexes.pop();
    const match = indexes?.pop();
    if (match !== undefined) {
      last = match;
      retained.add(oldBlocks[match]);
      newMiddle.push(oldBlocks[match]);
      continue;
    }
    newMiddle.push(buildBlock(root, blocks[index], options));
  }
  if (!isCurrent()) return;
  if (replacingAll) {
    root.replaceChildren(...newMiddle.flatMap((block) => block.nodes));
  } else {
    for (let i = prefix; i <= oldEnd; i++) {
      if (!retained.has(oldBlocks[i]))
        for (const node of oldBlocks[i].nodes) root.removeChild(node);
    }
    // Insert runs before their next unchanged neighbor without detaching it.
    let fragment: DocumentFragment | undefined;
    for (const block of newMiddle) {
      if (retained.has(block)) {
        if (fragment && block.nodes.length) {
          root.insertBefore(fragment, block.nodes[0]);
          fragment = undefined;
        }
      } else {
        fragment ??= root.ownerDocument.createDocumentFragment();
        fragment.append(...block.nodes);
      }
    }
    if (fragment) {
      let next: Node | null = null;
      for (let i = oldEnd + 1; i < oldBlocks.length && !next; i++)
        next = oldBlocks[i].nodes[0] ?? null;
      root.insertBefore(fragment, next);
    }
  }
  const nextBlocks = replacingAll
    ? newMiddle
    : [
        ...oldBlocks.slice(0, prefix),
        ...newMiddle,
        ...oldBlocks.slice(oldEnd + 1),
      ];
  rootStates.set(root, {
    theme: options.theme,
    mode: options.mode,
    documentId: options.documentId,
    blocks: nextBlocks,
  });
  await options.onMounted?.();
  if (isCurrent()) await hydrate(root, nextBlocks, options, isCurrent);
}
/** Web-only entry point. Mode/lock state and clipboard actions belong to the host. */
export async function renderDocument(
  root: HTMLElement,
  text: string,
  options: RenderOptions,
): Promise<void> {
  installReadOnlyScrollbars(root.ownerDocument);
  const revision = (revisions.get(root) ?? 0) + 1;
  revisions.set(root, revision);
  const isCurrent = () =>
    revisions.get(root) === revision && options.isActive?.() !== false;
  if (options.mode === "markdown") {
    let preview = previews.get(root.ownerDocument);
    if (!preview) {
      preview = createMarkdownPreview(root.ownerDocument);
      previews.set(root.ownerDocument, preview);
    }
    if (typeof preview.renderBlocks === "function") {
      await renderIncremental(root, text, options, preview, revision);
      return;
    }
  }
  rootStates.delete(root);
  if (options.mode === "mermaid") {
    const placeholder = root.ownerDocument.createElement("div");
    placeholder.className = "mmd";
    placeholder.dataset.src = text;
    const staged = root.ownerDocument.createElement("div");
    staged.replaceChildren(placeholder);
    await renderMermaidElements(staged, options.theme, () => !isCurrent());
    if (!isCurrent()) return;
    root.replaceChildren(...Array.from(staged.childNodes));
    fitMermaidElements(root);
    return;
  }
  let preview = previews.get(root.ownerDocument);
  if (!preview) {
    preview = createMarkdownPreview(root.ownerDocument);
    previews.set(root.ownerDocument, preview);
  }
  // Keep the current preview until highlighting and diagrams are ready.
  const staged = root.ownerDocument.createElement("div");
  staged.innerHTML = await preview.renderAsync(text, options.theme);
  if (!isCurrent()) return;
  await renderMermaidElements(staged, options.theme, () => !isCurrent());
  if (!isCurrent()) return;
  root.replaceChildren(...Array.from(staged.childNodes));
  fitMermaidElements(root);
  if (options.loadImage) {
    const pending = Array.from(
      root.querySelectorAll<HTMLElement>("[data-image-address]"),
    );
    for (let start = 0; start < pending.length && isCurrent(); start += 4) {
      await Promise.all(
        pending.slice(start, start + 4).map(async (placeholder) => {
          const address = placeholder.dataset.imageAddress?.trim() ?? "";
          if (!address || /^(?:[a-z][a-z0-9+.-]*:|\/)/i.test(address)) return;
          const source = await options
            .loadImage?.(address)
            .catch(() => undefined);
          if (!source?.startsWith("data:image/")) return;
          const image = localImage(placeholder, source);
          await image.decode().catch(() => {});
          if (isCurrent()) placeholder.replaceWith(image);
        }),
      );
    }
  }
}

export function clearDocumentPreview(root: HTMLElement): void {
  revisions.set(root, (revisions.get(root) ?? 0) + 1);
  rootStates.delete(root);
  root.replaceChildren();
}

export function releaseDocumentPreview(
  doc: Document,
  root?: HTMLElement,
): void {
  if (root) rootStates.delete(root);
  previews.get(doc)?.releaseMemory();
}
