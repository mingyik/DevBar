import { afterEach, expect, it, vi } from "vitest";
import { renderDocument } from "../src/doc/document";
import { exportPreview } from "../src/preview/export";
import { DocPage } from "../src/doc/page";

vi.mock("../src/preview/export", () => ({ exportPreview: vi.fn() }));
vi.mock("../src/doc/document", () => ({
  renderDocument: vi.fn(),
}));

afterEach(() => {
  vi.resetAllMocks();
  vi.unstubAllGlobals();
});

function deferred() {
  let resolve = () => {};
  const promise = new Promise<void>((done) => {
    resolve = done;
  });
  return { promise, resolve };
}

function splitPage(focused = false) {
  const frames: FrameRequestCallback[] = [];
  vi.stubGlobal("requestAnimationFrame", (callback: FrameRequestCallback) =>
    frames.push(callback),
  );
  vi.stubGlobal("document", { documentElement: { dataset: {} } });
  const editor = { scrollHeight: 500, clientHeight: 100, scrollTop: 0 };
  const preview = {
    scrollHeight: 900,
    clientHeight: 100,
    scrollTop: 0,
    classList: { toggle: () => {}, remove: vi.fn() },
    querySelectorAll: () => [],
  };
  const view = { hasFocus: focused, scrollDOM: editor };
  // Exercise the page's scroll and rendering methods without constructing CodeMirror.
  const page = Object.assign(Object.create(DocPage.prototype), {
    display: "split",
    layoutReadyAt: 0,
    previewAllowed: true,
    remoteImages: { refresh: vi.fn() },
    locked: true,
    mode: "markdown",
    renderKey: "",
    previewScrollBlocks: 0,
    exportButton: { disabled: false },
    shell: {
      view,
      preview,
      root: { hidden: false },
      updateInfo: vi.fn(),
      text: "# Heading",
    },
    text: () => "# Heading",
  }) as DocPage;
  const nextFrame = () => {
    for (const callback of frames.splice(0)) callback(0);
  };
  return { page, editor, preview, nextFrame };
}

it("does not scroll the focused editor from the preview", () => {
  const { page, editor, preview } = splitPage(true);
  editor.scrollTop = 100;
  preview.scrollTop = 600;
  page["syncSplitScroll"]("preview");
  expect(editor.scrollTop).toBe(100);
});

it("scrolls the preview from the focused editor", () => {
  const { page, editor, preview } = splitPage(true);
  editor.scrollTop = 100;
  page["syncSplitScroll"]("editor");
  expect(preview.scrollTop).toBe(200);
});

it("syncs both ways when the editor does not have focus", () => {
  const { page, editor, preview, nextFrame } = splitPage();
  editor.scrollTop = 100;
  page["syncSplitScroll"]("editor");
  expect(preview.scrollTop).toBe(200);
  nextFrame();
  preview.scrollTop = 600;
  page["syncSplitScroll"]("preview");
  expect(editor.scrollTop).toBe(300);
});

it("blocks preview scrolls during rendering and through the next frame", async () => {
  const { page, editor, preview, nextFrame } = splitPage();
  const work = deferred();
  vi.mocked(renderDocument).mockReturnValue(work.promise);
  const rendering = page.render();
  preview.scrollTop = 600;
  page["syncSplitScroll"]("preview");
  expect(editor.scrollTop).toBe(0);
  editor.scrollTop = 100;
  page["syncSplitScroll"]("editor");
  expect(preview.scrollTop).toBe(200);
  nextFrame();

  work.resolve();
  await rendering;
  nextFrame();
  preview.scrollTop = 400;
  page["syncSplitScroll"]("preview");
  expect(editor.scrollTop).toBe(100);
  nextFrame();

  page["syncSplitScroll"]("preview");
  expect(editor.scrollTop).toBe(200);
});

it("keeps reverse scrolling blocked until overlapping renders have settled", async () => {
  const { page, editor, preview, nextFrame } = splitPage();
  const old = deferred();
  const next = deferred();
  vi.mocked(renderDocument)
    .mockReturnValueOnce(old.promise)
    .mockReturnValueOnce(next.promise);
  const firstRender = page.render();
  Object.assign(page.shell, { text: "# Updated" });
  const secondRender = page.render();
  next.resolve();
  await secondRender;
  nextFrame();
  nextFrame();

  preview.scrollTop = 600;
  page["syncSplitScroll"]("preview");
  expect(editor.scrollTop).toBe(0);

  old.resolve();
  await firstRender;
  nextFrame();
  nextFrame();
  page["syncSplitScroll"]("preview");
  expect(editor.scrollTop).toBe(300);
});

it.each(["png", "pdf", "html"] as const)(
  "blocks stale %s exports on render failure and permits a retry",
  async (format) => {
    const { page } = splitPage();
    vi.mocked(renderDocument)
      .mockRejectedValueOnce(new Error("render failed"))
      .mockResolvedValueOnce(undefined);
    await page.export(format);
    expect(exportPreview).not.toHaveBeenCalled();
    await page.export(format);
    expect(exportPreview).toHaveBeenCalledOnce();
  },
);
it("does not export a document replaced during rendering", async () => {
  const { page } = splitPage();
  const wait = deferred();
  vi.mocked(renderDocument).mockReturnValueOnce(wait.promise);
  const result = page.export("pdf");
  Object.assign(page, { importRevision: 1 });
  wait.resolve();
  await result;
  expect(exportPreview).not.toHaveBeenCalled();
});

it("reports failed renders, ignores superseded loads and signals success on a visible frame", async () => {
  const { page, preview, nextFrame } = splitPage();
  const postMessage = vi.fn().mockResolvedValue("{}");
  vi.stubGlobal("window", {
    webkit: { messageHandlers: { devbar: { postMessage } } },
  });
  vi.stubGlobal("getComputedStyle", () => ({ visibility: "visible" }));
  Object.assign(preview, { getClientRects: () => [{}] });
  Object.assign(page, { loadID: 1, importRevision: 1, documentID: "test" });
  const render = vi
    .spyOn(page, "render")
    .mockResolvedValueOnce(false)
    .mockResolvedValue(true);
  await page["finishImport"](1);
  expect(postMessage).toHaveBeenCalledWith(
    expect.stringContaining("doc.renderFailed"),
  );
  postMessage.mockClear();
  await page["finishImport"](1);
  page.setPreviewPending(true, 2);
  page.setPreviewPending(false, 1);
  nextFrame();
  expect(postMessage).not.toHaveBeenCalled();
  page.retryPreview(2);
  await Promise.resolve();
  expect(render).toHaveBeenCalledTimes(3);
  expect(postMessage).not.toHaveBeenCalled();
  nextFrame();
  expect(postMessage).toHaveBeenCalledWith(
    expect.stringContaining("doc.loaded"),
  );
});

it.each(["png", "pdf", "html"] as const)(
  "reveals prose before hydration and gates %s export on the complete render",
  async (format) => {
    const { page, preview, nextFrame } = splitPage();
    Object.assign(page, { loadID: 5, importRevision: 5, documentID: "first" });
    Object.assign(preview, { getClientRects: () => [{}] });
    vi.stubGlobal("getComputedStyle", () => ({ visibility: "visible" }));
    const events: string[] = [];
    vi.stubGlobal("window", {
      webkit: {
        messageHandlers: {
          devbar: {
            postMessage: async (raw: string) => {
              events.push(JSON.parse(raw).type);
              return "{}";
            },
          },
        },
      },
    });
    const gate = deferred();
    vi.mocked(renderDocument).mockImplementationOnce(
      async (_root, _text, options) => {
        await options.onMounted?.();
        await gate.promise;
      },
    );
    const opening = page["finishImport"](5);
    nextFrame();
    expect(events).toEqual(["doc.loaded"]);
    expect(preview.classList.remove).toHaveBeenCalledWith(
      "document-preview-pending",
    );
    const exporting = page.export(format);
    await Promise.resolve();
    expect(exportPreview).not.toHaveBeenCalled();
    gate.resolve();
    await Promise.all([opening, exporting]);
    expect(events).toEqual(["doc.loaded", "doc.hydrated"]);
    expect(exportPreview).toHaveBeenCalledWith(page.shell, undefined, format);
  },
);
