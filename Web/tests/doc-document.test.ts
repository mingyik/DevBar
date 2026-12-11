import { expect, it, vi } from "vitest";
const state = vi.hoisted(() => ({
  release: () => {},
  slow: Promise.resolve(),
}));
vi.mock("../src/doc/preview", () => ({
  createMarkdownPreview: () => ({
    render: (text: string) => text,
    renderAsync: async (text: string, theme: string) => {
      if (text === "old") await state.slow;
      return text + ":" + theme;
    },
  }),
}));
vi.mock("../src/doc/mermaid", () => ({
  fitMermaidElements: () => {},
  renderMermaidElements: async () => {},
}));
import { renderDocument } from "../src/doc/document";
it("latest content and theme survive an older pending highlight", async () => {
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
  let startDecoding = () => {};
  let finishDecoding = () => {};
  const decoding = new Promise<void>((resolve) => {
    startDecoding = resolve;
  });
  const decoded = new Promise<void>((resolve) => {
    finishDecoding = resolve;
  });
  const image = {
    src: "",
    alt: "",
    decode: () => {
      startDecoding();
      return decoded;
    },
  };
  const placeholder = {
    dataset: { imageAddress: "media/local.png", imageAlt: "Local image" },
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
  finishDecoding();
  await rendering;
  expect(placeholder.replaceWith).toHaveBeenCalledWith(image);
});
