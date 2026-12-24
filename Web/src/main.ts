import { strings } from "./strings";
export const entryName = "DevBar";
import { decodeEnvelope, type JSONValue } from "./bridge/envelope";
import { refreshTreeTheme } from "./editor/library-theme";
import { post } from "./bridge/client";
import { startTransform } from "./tools/json/client";
import { routeImport } from "./tools/json/actions";
import { DocPage } from "./doc/page";
import "./styles/prose.css";
import "./styles/code.css";
import "./styles/table.css";
import "./styles/mermaid.css";
import { QRPage } from "./qr/page";
import { JsonPage } from "./tools/json/page";
import { PageShell, type PageState } from "./editor/page-shell";
import { installReadOnlyScrollbars } from "./styles/readonly-scroll";
import "./styles/app.css";
import "./styles/pages.css";
import "./styles/contrast.css";
import "./theme/tokens.css";

type Page = "json" | "qr" | "doc";
let current: Page | undefined;
let generation: unknown;
let transitions: Promise<void> = Promise.resolve();
let autoImport = false;
const pages = new Map<Page, PageShell>();
const importGenerations = new Map<Page, number>();
function beginImport(page: Page): number {
  const generation = (importGenerations.get(page) ?? 0) + 1;
  importGenerations.set(page, generation);
  return generation;
}
let json: JsonPage;
let qr: QRPage;
let doc: DocPage;
let saveTimer: ReturnType<typeof setTimeout> | undefined;
const bridge = {
  async receive(raw: string): Promise<JSONValue> {
    const { type, payload } = decodeEnvelope(raw);
    if (payload.generation !== undefined && generation !== payload.generation)
      return {};
    switch (type) {
      case "theme.set":
        document.documentElement.dataset.theme =
          payload.theme === "dark" ? "dark" : "light";
        refreshTreeTheme();
        doc?.refresh();
        break;
      case "panel.size":
        document.documentElement.dataset.size =
          payload.size === "large" ? "large" : "normal";
        doc?.refresh();
        break;
      case "settings.set":
        autoImport = payload.autoImport !== false;
        break;
      case "screen.show": {
        const value = payload.page ?? payload.screen;
        const next = value === "qr" ? "qr" : value === "doc" ? "doc" : "json";
        transitions = transitions.catch(() => {}).then(() => show(next));
        await transitions;
        break;
      }
      case "screen.hide":
        transitions = transitions
          .catch(() => {})
          .then(async () => {
            if (!current) return;
            await save();
            current = undefined;
            for (const shell of pages.values()) shell.root.hidden = true;
            json.releaseMemory();
            qr.releaseMemory();
            await doc.releaseMemory();
          });
        await transitions;
        break;
      case "tools.import": {
        const page = payload.page === "qr" ? "qr" : "json";
        await importText(
          page,
          typeof payload.text === "string" ? payload.text : "",
          payload.mode === "ifEmpty",
          typeof payload.fileName === "string" ? payload.fileName : null,
        );
        break;
      }
      case "doc.previewPending":
        doc.setPreviewPending(payload.pending === true, payload.loadID);
        break;
      case "doc.toggleMode":
      case "doc.cycleMode":
        await transitions.catch(() => {});
        if (current === "doc") await doc.togglePreview();
        else if (current === "qr") await qr.togglePreview();
        break;
      case "doc.triggerSave":
        await transitions.catch(() => {});
        if (current === "doc") await doc.save(payload.needsLocation === true);
        break;
      case "doc.saveFailed":
        await transitions.catch(() => {});
        if (current === "doc") doc.showSaveFailure();
        break;
      case "json.clear":
        await transitions.catch(() => {});
        if (current === "json") json.clear();
        break;
      case "qr.clear":
        await transitions.catch(() => {});
        if (current === "qr") qr.clear();
        break;
      case "doc.clear":
        await transitions.catch(() => {});
        if (current === "doc") doc.clear();
        break;
      case "doc.reset":
        await transitions.catch(() => {});
        await doc.restore({
          text: "",
          savedText: "",
          display: payload.display === "split" ? "split" : "preview",
        });
        scheduleSave("doc");
        break;
      case "doc.exportImage":
        await transitions.catch(() => {});
        if (current === "doc") await doc.export();
        break;
      case "doc.retry":
        if (typeof payload.loadID === "number")
          doc.retryPreview(payload.loadID);
        break;
      case "doc.import": {
        const admission = await post("input.check", {
          bytes: new TextEncoder().encode(
            typeof payload.text === "string" ? payload.text : "",
          ).length,
        });
        if (admission.allowed === false) {
          await post("doc.renderFailed", {
            loadID: payload.loadID,
            documentId: payload.documentId,
          });
          break;
        }
        doc.import(
          typeof payload.text === "string" ? payload.text : "",
          typeof payload.fileName === "string" ? payload.fileName : null,
          payload.docMode === "mermaid"
            ? "mermaid"
            : payload.docMode === "markdown"
              ? "markdown"
              : undefined,
          typeof payload.documentId === "string" ? payload.documentId : null,
          typeof payload.savedText === "string" ? payload.savedText : undefined,
          payload.display === "preview" ||
            payload.display === "split" ||
            payload.display === "source"
            ? payload.display
            : undefined,
          typeof payload.modeLocked === "boolean"
            ? payload.modeLocked
            : undefined,
          typeof payload.loadID === "number" ? payload.loadID : undefined,
        );
        scheduleSave("doc");
        break;
      }
      case "doc.display":
        doc.setDisplayMode(
          payload.mode === "preview"
            ? "preview"
            : payload.mode === "split"
              ? "split"
              : "source",
        );
        break;
      case "screen.autoImport":
        if (current) await autoImportIfEmpty(current);
        break;
      case "memory.flush":
        transitions = transitions
          .catch(() => {})
          .then(async () => {
            await save(true);
            current = undefined;
            json.releaseMemory();
            qr.releaseMemory();
            await doc.releaseMemory();
          });
        await transitions;
        return { ok: true };
      case "state.flush":
        // Native owns disposal after checking visibility again. No destructive
        // work may run here after an asynchronous save races a reopen.
        await transitions.catch(() => {});
        await save(true);
        if (payload.cacheDraft === true) await doc.cacheDraft();
        return { ok: true };
    }
    return {};
  },
  docStatus(text?: string | null) {
    return doc.documentStatus(text);
  },
  docText() {
    return doc.documentText();
  },
  docMode() {
    return doc.documentMode();
  },
  docRename(name: string, id: string | null) {
    doc.rename(name, id);
    scheduleSave("doc");
  },
  docAssets(text: string) {
    return doc.assetReferences(text);
  },
  docImageTarget(id: string | null, x: number | null, y: number | null) {
    return doc.imageTarget(id, x, y);
  },
  docImageDrag(x: number | null, y: number | null) {
    doc.imageDrag(x, y);
  },
  docInsertImages(...args: Parameters<typeof doc.dropImages>) {
    return doc.dropImages(...args);
  },
  docState() {
    return doc.state();
  },
  docMarkSaved(
    text: string,
    fileName: string | null,
    documentId: string | null,
    original?: string | null,
  ) {
    doc.markSaved(text, fileName, documentId, original);
    return { ok: true };
  },
};
declare global {
  interface Window {
    __devbar: typeof bridge;
  }
}
if (typeof document !== "undefined") {
  void start();
}
async function start(): Promise<void> {
  const entryModuleStart = performance.now();
  let pageShellCreated = 0;
  installReadOnlyScrollbars(document);
  const initial = await post("app.bootstrap");
  generation = initial.generation;
  applyConfig(initial);
  const order: Page[] = ["json", "qr", "doc"];
  const target = order.find((page) => page === initial.targetPage);
  if (target) order.unshift(...order.splice(order.indexOf(target), 1));
  const startLoad = performance.now();
  const states = new Map(
    order.map((screen) => [screen, post("state.load", { screen })]),
  );
  const loadDuration = Promise.all(states.values()).then(
    () => performance.now() - startLoad,
  );
  for (const page of order) {
    const id = page === "json" ? "tools" : page;
    const root = document.getElementById(id);
    if (!root) throw new Error(`missing ${id}`);
    const startShell = performance.now();
    const shell = new PageShell(root, page);
    root.hidden = true;
    if (page === "json") json = new JsonPage(shell);
    if (page === "qr") qr = new QRPage(shell);
    if (page === "doc") doc = new DocPage(shell);
    pages.set(page, shell);
    pageShellCreated += performance.now() - startShell;
    const reply = (await states.get(page))!;
    if (
      page === "doc" &&
      (initial.previewPending === true || reply.previewPending === true)
    )
      doc.setPreviewPending(true, initial.loadID);
    if (reply.state && typeof reply.state === "object")
      if (page === "json")
        await json.restore(reply.state as Partial<PageState>);
      else if (page === "qr")
        await qr.restore(reply.state as Partial<PageState>);
      else {
        await doc.restore(reply.state as Partial<PageState>);
      }
    shell.onStateChange = () => scheduleSave(page);
  }
  const stateLoad = await loadDuration;
  window.__devbar = bridge;
  const reply = await post("app.ready", {
    version: "1",
    documentStart:
      performance.getEntriesByName("documentStart")[0]?.startTime ?? 0,
    entryModuleStart,
    pageShellCreated,
    stateLoad,
  });
  applyConfig(reply);
  doc.setPreviewPending(reply.previewPending === true, reply.loadID);
}
function applyConfig(reply: Record<string, unknown>) {
  document.documentElement.dataset.size =
    reply.panelSize === "large" ? "large" : "normal";
  document.documentElement.dataset.theme =
    reply.theme === "dark" ? "dark" : "light";
  if (reply.settings && typeof reply.settings === "object") {
    const settings = reply.settings as Record<string, unknown>;
    autoImport = settings.autoImport !== false;
  }
}
async function show(page: Page): Promise<void> {
  if (current === page) return;
  if (current) {
    await save();
    if (current === "json") json.releaseMemory();
    if (current === "qr") qr.releaseMemory();
    if (current === "doc") await doc.releaseMemory();
  }
  current = page;
  for (const [name, shell] of pages) shell.root.hidden = name !== page;
  const shell = pages.get(page)!;
  if (page === "doc") doc.refresh();
  if (page === "json") await json.refresh();
  if (page === "qr") await qr.refresh();
  shell.view.focus();
  await autoImportIfEmpty(page);
}
async function autoImportIfEmpty(page: Page) {
  const shell = pages.get(page)!;
  if (autoImport && shell.text === "" && page !== "doc") {
    const revision = shell.revision;
    const generation = importGenerations.get(page);
    const reply = await post("clipboard.readText");
    if (
      revision === shell.revision &&
      generation === importGenerations.get(page) &&
      current === page &&
      reply.status === "ok" &&
      typeof reply.text === "string" &&
      shell.text === ""
    )
      await importText(page, reply.text, true, null);
  }
}
async function importText(
  page: Page,
  text: string,
  ifEmpty: boolean,
  fileName: string | null,
): Promise<void> {
  const shell = pages.get(page);
  if (!shell || (ifEmpty && shell.text !== "")) return;
  const admission = await post("input.check", {
    bytes: new TextEncoder().encode(text).length,
  });
  if (admission.allowed === false) return;
  const revision = shell.revision;
  const generation = beginImport(page);
  let incoming = text;
  if (page === "json") {
    const result = await startTransform("format", text).result;
    if (result.status === "success") incoming = result.text;
    if (
      revision !== shell.revision ||
      generation !== importGenerations.get(page)
    )
      return;
    json.setEncoding(routeImport(text).encoding);
  }
  shell.showPreview(false);
  shell.replace(incoming, "devbar.import");
  shell.fileName = fileName;
  shell.updateInfo();
  if (page === "json") await json.analyze();
  scheduleSave(page);
}
const dirty = new Map<Page, number>();
let revision = 0;
let saving = Promise.resolve();
function scheduleSave(page: Page): void {
  dirty.set(page, ++revision);
  clearTimeout(saveTimer);
  saveTimer = setTimeout(() => {
    void save().catch(() => post("ui.toast", { text: strings.saveFailed }));
  }, 1000);
}
function save(force = false): Promise<void> {
  saving = saving
    .catch(() => {})
    .then(async () => {
      for (const [screen, shell] of pages) {
        const version = dirty.get(screen);
        if (!force && version === undefined) continue;
        const state =
          screen === "json"
            ? json.state()
            : screen === "doc"
              ? doc.state()
              : shell.state();
        const reply = await post("state.save", {
          screen,
          state: state as unknown as JSONValue,
        });
        if (reply.ok === false) throw new Error("state save failed");
        if (dirty.get(screen) === version) dirty.delete(screen);
      }
    });
  return saving;
}
export function activePage(): string {
  return current ?? "";
}
