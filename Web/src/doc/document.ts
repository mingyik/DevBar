import { installReadOnlyScrollbars } from "../styles/readonly-scroll";
import { createMarkdownPreview } from "./preview";
import type { MarkdownPreview, PreviewBlock } from "./preview";
import { fitMermaidElements, renderMermaidElements } from "./mermaid";
import type { Theme } from "./highlight";
import type { DocMode } from "./mode";
const revisions = new WeakMap<HTMLElement, number>();
const previews = new WeakMap<Document, MarkdownPreview>();
type BlockState = PreviewBlock & { nodes: Node[] };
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
  loadImage?: (address: string) => Promise<string | undefined>;
};
function blockNodes(doc: Document, html: string): Node[] {
  const template = doc.createElement("template");
  template.innerHTML = html;
  return Array.from(template.content.childNodes);
}
async function buildBlock(
  root: HTMLElement,
  block: PreviewBlock,
  options: RenderOptions,
  isCurrent: () => boolean,
): Promise<BlockState | null> {
  const doc = root.ownerDocument;
  const host = doc.createElement("div");
  host.append(...blockNodes(doc, block.html));
  if (host.querySelector(".mmd[data-src]")) {
    await renderMermaidElements(host, options.theme, () => !isCurrent());
    if (!isCurrent()) return null;
  }
  if (options.loadImage && host.querySelector("[data-image-address]")) {
    const pending = Array.from(
      host.querySelectorAll<HTMLElement>("[data-image-address]"),
    );
    for (let start = 0; start < pending.length && isCurrent(); start += 4) {
      await Promise.all(
        pending.slice(start, start + 4).map(async (placeholder) => {
          if (!isCurrent()) return;
          const source = await options
            .loadImage?.(placeholder.dataset.imageAddress ?? "")
            .catch(() => undefined);
          if (!source?.startsWith("data:image/")) return;
          const image = doc.createElement("img");
          image.alt = placeholder.dataset.imageAlt ?? "";
          image.src = source;
          await image.decode().catch(() => {});
          if (isCurrent()) placeholder.replaceWith(image);
        }),
      );
    }
    if (!isCurrent()) return null;
  }
  return { ...block, nodes: Array.from(host.childNodes) };
}
async function renderIncremental(
  root: HTMLElement,
  text: string,
  options: RenderOptions,
  preview: MarkdownPreview,
  revision: number,
): Promise<void> {
  const isCurrent = () => revisions.get(root) === revision;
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
  const newMiddle: BlockState[] = [];
  for (let index = prefix; index <= newEnd; index += 1) {
    const block = await buildBlock(root, blocks[index], options, isCurrent);
    if (!block || !isCurrent()) return;
    newMiddle.push(block);
  }
  if (!isCurrent()) return;
  if (replacingAll) {
    root.replaceChildren(...newMiddle.flatMap((block) => block.nodes));
  } else {
    const oldMiddle = oldBlocks.slice(prefix, oldEnd + 1);
    const suffix = oldBlocks.slice(oldEnd + 1);
    const referenceNode =
      suffix
        .flatMap((block) => block.nodes)
        .find((node) => node.parentNode === root) ?? null;
    for (const block of oldMiddle)
      for (const node of block.nodes)
        if (node.parentNode === root) root.removeChild(node);
    if (newMiddle.length > 0) {
      const fragment = root.ownerDocument.createDocumentFragment();
      for (const block of newMiddle)
        for (const node of block.nodes) fragment.append(node);
      root.insertBefore(fragment, referenceNode);
    }
  }
  rootStates.set(root, {
    theme: options.theme,
    mode: options.mode,
    documentId: options.documentId,
    blocks: replacingAll
      ? newMiddle
      : [
          ...oldBlocks.slice(0, prefix),
          ...newMiddle,
          ...oldBlocks.slice(oldEnd + 1),
        ],
  });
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
  const isCurrent = () => revisions.get(root) === revision;
  if (options.mode === "markdown") {
    let preview = previews.get(root.ownerDocument);
    if (!preview) {
      preview = createMarkdownPreview(root.ownerDocument);
      previews.set(root.ownerDocument, preview);
    }
    if (typeof preview.renderBlocks === "function") {
      await renderIncremental(root, text, options, preview, revision);
      if (!isCurrent()) return;
      fitMermaidElements(root);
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
          const source = await options
            .loadImage?.(placeholder.dataset.imageAddress ?? "")
            .catch(() => undefined);
          if (!source?.startsWith("data:image/")) return;
          const image = root.ownerDocument.createElement("img");
          image.alt = placeholder.dataset.imageAlt ?? "";
          image.src = source;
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
