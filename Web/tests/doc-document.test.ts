import { expect, it, vi } from "vitest";
type MockBlock = { key: string; html: string };
const state = vi.hoisted(() => ({
  fit: vi.fn(),
  release: () => {},
  slow: Promise.resolve(),
  blocks: undefined as
    | ((
        text: string,
        theme: string,
        isCurrent?: () => boolean,
      ) => Promise<MockBlock[] | null>)
    | undefined,
}));
vi.mock("../src/doc/preview", () => ({
  createMarkdownPreview: () => ({
    render: (text: string) => text,
    renderAsync: async (text: string, theme: string) => {
      if (text === "old") await state.slow;
      return text + ":" + theme;
    },
    ...(state.blocks
      ? {
          renderBlocks: (
            text: string,
            theme: string,
            isCurrent?: () => boolean,
          ) => state.blocks!(text, theme, isCurrent),
        }
      : {}),
  }),
}));
vi.mock("../src/doc/mermaid", () => ({
  fitMermaidElements: state.fit,
  renderMermaidElements: async () => {},
}));
import { renderDocument } from "../src/doc/document";

class FakeNode {
  parentNode: FakeElement | null = null;
  readonly text: string;
  constructor(text: string) {
    this.text = text;
  }
  get textContent(): string {
    return this.text;
  }
}
class FakeElement extends FakeNode {
  readonly childNodes: FakeNode[] = [];
  readonly tag: string;
  readonly ownerDocument: FakeDocument;
  className = "";
  readonly dataset: Record<string, string> = {};
  constructor(ownerDocument: FakeDocument, tag: string) {
    super("");
    this.tag = tag;
    this.ownerDocument = ownerDocument;
  }
  get textContent(): string {
    return this.childNodes.map((node) => node.textContent).join("");
  }
  append(...nodes: FakeNode[]) {
    for (const node of nodes) this.insertBefore(node, null);
  }
  insertBefore(
    node: FakeNode | { childNodes: FakeNode[] },
    reference: FakeNode | null,
  ) {
    if ("tag" in node && node.tag === "fragment") {
      const children = [...(node as FakeElement).childNodes];
      (node as FakeElement).childNodes.length = 0;
      for (const child of children) child.parentNode = null;
      const index = reference ? this.childNodes.indexOf(reference) : -1;
      children.forEach((child, offset) => {
        child.parentNode = this;
        if (index < 0) this.childNodes.push(child);
        else this.childNodes.splice(index + offset, 0, child);
      });
      return;
    }
    const child = node as FakeNode;
    if (child.parentNode) {
      const old = child.parentNode.childNodes.indexOf(child);
      if (old >= 0) child.parentNode.childNodes.splice(old, 1);
    }
    child.parentNode = this;
    const index = reference ? this.childNodes.indexOf(reference) : -1;
    if (index < 0) this.childNodes.push(child);
    else this.childNodes.splice(index, 0, child);
  }
  removeChild(node: FakeNode) {
    const index = this.childNodes.indexOf(node);
    if (index >= 0) this.childNodes.splice(index, 1);
    node.parentNode = null;
  }
  replaceChildren(...nodes: FakeNode[]) {
    for (const node of this.childNodes) node.parentNode = null;
    this.childNodes.length = 0;
    for (const node of nodes) {
      if (node.parentNode) {
        const index = node.parentNode.childNodes.indexOf(node);
        if (index >= 0) node.parentNode.childNodes.splice(index, 1);
      }
      node.parentNode = this;
      this.childNodes.push(node);
    }
  }
  querySelector(): unknown {
    return null;
  }
  querySelectorAll(): unknown[] {
    return [];
  }
}
class FakeTemplate {
  readonly content = { childNodes: [] as FakeNode[] };
  set innerHTML(value: string) {
    this.content.childNodes = value ? [new FakeNode(value)] : [];
  }
}
class FakeDocument {
  constructor() {
    this.defaultView = undefined;
  }
  defaultView: undefined;
  createElement(tag: string) {
    if (tag === "template") return new FakeTemplate();
    return new FakeElement(this, tag);
  }
  createDocumentFragment() {
    return new FakeElement(this, "fragment");
  }
}
function fakeRoot() {
  const ownerDocument = new FakeDocument();
  return new FakeElement(ownerDocument, "root") as unknown as HTMLElement &
    FakeElement;
}

it("latest content and theme survive an older pending highlight", async () => {
  state.blocks = undefined;
  state.slow = new Promise<void>((resolve) => {
    state.release = resolve;
  });
  const doc = {
    createElement: () => ({
      innerHTML: "",
      get childNodes() {
        return [this.innerHTML];
      },
    }),
  };
  const root = {
    ownerDocument: doc,
    innerHTML: "",
    replaceChildren(this: { innerHTML: string }, ...nodes: unknown[]) {
      this.innerHTML = nodes.join("");
    },
  } as unknown as HTMLElement;
  const old = renderDocument(root, "old", { theme: "light", mode: "markdown" });
  await renderDocument(root, "new", { theme: "dark", mode: "markdown" });
  expect(root.innerHTML).toBe("new:dark");
  state.release();
  await old;
  expect(root.innerHTML).toBe("new:dark");
});

it("replaces a local image placeholder only after decoding the image", async () => {
  state.blocks = undefined;
  let resolveDecoding = () => {};
  let resolveDecoded = () => {};
  const decoding = new Promise<void>((resolve) => {
    resolveDecoding = resolve;
  });
  const decoded = new Promise<void>((resolve) => {
    resolveDecoded = resolve;
  });
  const image = {
    src: "",
    alt: "",
    decode: () => {
      resolveDecoding();
      return decoded;
    },
  };
  const placeholder = {
    ownerDocument: { createElement: () => image },
    dataset: { imageAddress: "media/local.png", imageAlt: "Local image-w300" },
    replaceWith: vi.fn(),
  };
  const root = {
    ownerDocument: {
      createElement: (tag: string) =>
        tag === "img" ? image : { innerHTML: "", childNodes: [] },
    },
    replaceChildren: () => {},
    querySelectorAll: () => [placeholder],
  } as unknown as HTMLElement;
  const rendering = renderDocument(root, "preview", {
    theme: "light",
    mode: "markdown",
    loadImage: async () => "data:image/png;base64,abc",
  });
  await decoding;
  expect(placeholder.replaceWith).not.toHaveBeenCalled();
  resolveDecoded();
  await rendering;
  expect(placeholder.replaceWith).toHaveBeenCalledWith(image);
  expect(image).toMatchObject({ alt: "Local image", width: 300 });
});

it("reuses unchanged block DOM and replaces only edited blocks", async () => {
  state.blocks = async (text) =>
    text.split("\n").map((line) => ({ key: line, html: line }));
  try {
    const root = fakeRoot();
    await renderDocument(root, "one\ntwo", {
      theme: "dark",
      mode: "markdown",
    });
    state.fit.mockClear();
    const first = root.childNodes[0];
    const second = root.childNodes[1];
    expect(root.childNodes.map((node) => node.textContent)).toEqual([
      "one",
      "two",
    ]);
    await renderDocument(root, "one\ntwo updated", {
      theme: "dark",
      mode: "markdown",
    });
    expect(root.childNodes[0]).toBe(first);
    expect(root.childNodes[1]).not.toBe(second);
    expect(state.fit).not.toHaveBeenCalled();
    expect(root.childNodes.map((node) => node.textContent)).toEqual([
      "one",
      "two updated",
    ]);
  } finally {
    state.blocks = undefined;
  }
});

it("replaces previous blocks instead of appending when the theme changes", async () => {
  state.blocks = async (text, theme) =>
    text.split("\n").map((line) => ({
      key: line,
      html: `${theme}:${line}`,
    }));
  try {
    const root = fakeRoot();
    await renderDocument(root, "one\ntwo", {
      theme: "dark",
      mode: "markdown",
    });
    await renderDocument(root, "one\ntwo", {
      theme: "light",
      mode: "markdown",
    });
    expect(root.childNodes.map((node) => node.textContent)).toEqual([
      "light:one",
      "light:two",
    ]);
  } finally {
    state.blocks = undefined;
  }
});
it("replaces pure Mermaid content when switching back to Markdown", async () => {
  state.blocks = async (text) =>
    text.split("\n").map((line) => ({ key: line, html: line }));
  try {
    const root = fakeRoot();
    await renderDocument(root, "flowchart LR\n A-->B", {
      theme: "dark",
      mode: "mermaid",
    });
    expect(root.childNodes).toHaveLength(1);
    await renderDocument(root, "one\ntwo", {
      theme: "dark",
      mode: "markdown",
    });
    expect(root.childNodes.map((node) => node.textContent)).toEqual([
      "one",
      "two",
    ]);
  } finally {
    state.blocks = undefined;
  }
});
it("does not reuse rendered image blocks across document identities", async () => {
  state.blocks = async (text) =>
    text.split("\n").map((line) => ({ key: line, html: line }));
  try {
    const root = fakeRoot();
    await renderDocument(root, "same\npath", {
      theme: "dark",
      mode: "markdown",
      documentId: "document-a",
    });
    const fromFirstDocument = root.childNodes[0];
    await renderDocument(root, "same\npath", {
      theme: "dark",
      mode: "markdown",
      documentId: "document-b",
    });
    expect(root.childNodes[0]).not.toBe(fromFirstDocument);
    expect(root.childNodes.map((node) => node.textContent)).toEqual([
      "same",
      "path",
    ]);
  } finally {
    state.blocks = undefined;
  }
});
it("drops an older pending block render after newer content commits", async () => {
  let releaseOld = () => {};
  state.blocks = async (text) => {
    if (text === "old\nslow") {
      await new Promise<void>((resolve) => {
        releaseOld = resolve;
      });
    }
    return text.split("\n").map((line) => ({ key: line, html: line }));
  };
  try {
    const root = fakeRoot();
    const old = renderDocument(root, "old\nslow", {
      theme: "dark",
      mode: "markdown",
    });
    const current = renderDocument(root, "old\nnew", {
      theme: "dark",
      mode: "markdown",
    });
    await current;
    releaseOld();
    await old;
    expect(root.childNodes.map((node) => node.textContent)).toEqual([
      "old",
      "new",
    ]);
  } finally {
    state.blocks = undefined;
  }
});
it("keeps unchanged middle nodes attached across disjoint edits including duplicates", async () => {
  state.blocks = async (text) =>
    text.split("\n").map((line) => ({ key: line, html: line }));
  try {
    const root = fakeRoot();
    const draw = (text: string) =>
      renderDocument(root, text, { mode: "markdown", theme: "dark" });
    await draw("a\nsame\nfigure\nsame\nz");
    const original = Array.from(root.childNodes);
    const remove = vi.spyOn(root, "removeChild");
    await draw("first\nnew\nsame\nfigure\nsame\nlast");
    expect(root.childNodes.map((n) => n.textContent)).toEqual([
      "first",
      "new",
      "same",
      "figure",
      "same",
      "last",
    ]);
    for (const i of [1, 2, 3]) {
      expect(root.childNodes[i + 1]).toBe(original[i]);
      expect(remove).not.toHaveBeenCalledWith(original[i]);
    }
  } finally {
    state.blocks = undefined;
  }
});
it("retries missing local images after an edit without reloading successful or remote images", async () => {
  state.blocks = async (text) =>
    text.split("\n").map((line) => ({ key: line, html: line }));
  const root = fakeRoot();
  const draw = async (text: string) =>
    renderDocument(root, text, {
      mode: "markdown",
      theme: "dark",
      loadImage: load,
    });
  const load = vi.fn(async (address: string) =>
    address === "missing.png" && !available
      ? undefined
      : "data:image/png;base64,abc",
  );
  let available = false;
  const placeholders = [
    "missing.png",
    "ok.png",
    "https://invalid.example/a.png",
  ].map((imageAddress) => ({
    dataset: { imageAddress },
    ownerDocument: { createElement: () => ({ decode: async () => {} }) },
    replaceWith: vi.fn(),
  }));
  const query = vi
    .spyOn(FakeElement.prototype, "querySelector")
    .mockImplementation(function (this: FakeElement, selector?: string) {
      return selector === "[data-image-address]" &&
        this.textContent === "images"
        ? placeholders[0]
        : null;
    });
  const all = vi
    .spyOn(FakeElement.prototype, "querySelectorAll")
    .mockReturnValue(placeholders);
  try {
    await draw("images\nfirst");
    expect(load).toHaveBeenCalledTimes(2);
    expect(placeholders[0].replaceWith).not.toHaveBeenCalled();
    const original = root.childNodes[0];
    available = true;
    await draw("images\nsecond");
    await draw("images\nthird");
    expect(root.childNodes[0]).toBe(original);
    expect(load.mock.calls.map(([url]) => url)).toEqual([
      "missing.png",
      "ok.png",
      "missing.png",
    ]);
    expect(placeholders[0].replaceWith).toHaveBeenCalledOnce();
  } finally {
    state.blocks = undefined;
    query.mockRestore();
    all.mockRestore();
  }
});
