import { bindLocalImages } from "./local-image";
import { isolateHistory } from "@codemirror/commands";
import {
  documentHistory,
  documentMetadata,
  metadataField,
  sourceText,
} from "./state";
import { Compartment, Prec, Transaction } from "@codemirror/state";
import { syntaxHighlighting } from "@codemirror/language";
import { markdown } from "@codemirror/lang-markdown";
import { documentLanguages } from "./languages";
import { devbarMarkdownHighlightStyle } from "../theme/cm-highlight";
import {
  PageShell,
  element,
  iconButton,
  setButtonLabel,
  setIcon,
} from "../editor/page-shell";
import type { PageState } from "../editor/page-shell";
import { post } from "../bridge/client";
import { strings } from "../strings";
import { exportPreview, type PreviewExportFormat } from "../preview/export";
import {
  clearDocumentPreview,
  releaseDocumentPreview,
  renderDocument,
} from "./document";
import { bindPreviewLinks } from "./preview";
import {
  detectDocMode,
  isDirty,
  nextDisplayMode,
  type DisplayMode,
  type DocMode,
} from "./mode";
import {
  fitMermaidElements,
  releaseMermaidCache,
  svgToPngBase64,
} from "./mermaid";
import { releaseHighlighter } from "./highlight";

export function previewDebounceDelay(textLength: number): number {
  const length = Math.max(0, textLength);
  return Math.min(85, Math.max(30, Math.round(28 + Math.sqrt(length) * 0.4)));
}
export function previewMaxWait(textLength: number): number {
  const delay = previewDebounceDelay(textLength);
  return Math.min(240, Math.max(120, Math.round(delay * 3)));
}
export type DocumentState = PageState & {
  docMode?: DocMode;
  modeLocked?: boolean;
  display?: DisplayMode;
  savedText?: string;
  documentId?: string | null;
};
export class DocPage {
  private language = new Compartment();
  private mode: DocMode = "markdown";
  private closeImage: () => void;
  private languageMode: DocMode = "markdown";
  private locked = false;
  private display: DisplayMode = "preview";
  private savedText = "";
  private draftTimer: ReturnType<typeof setTimeout> | undefined;
  private documentID: string | null = null;
  private previewAllowed = true;
  private saveInProgress = false;
  private exportInProgress = false;
  private timer: ReturnType<typeof setTimeout> | undefined;
  private previewTimer: ReturnType<typeof setTimeout> | undefined;
  private previewPendingSince: number | undefined;
  private infoTimer: ReturnType<typeof setTimeout> | undefined;
  private renderKey = "";
  private importRevision = 0;
  private released = false;
  private layoutReadyAt = 0;
  private scrollSource: "editor" | "preview" | null = null;
  private previewScrollBlocks = 0;
  private pending: Promise<boolean> = Promise.resolve(false);
  private toggle: HTMLButtonElement;
  private clearButton: HTMLButtonElement;
  private exportButton: HTMLButtonElement;
  private exportMenu = element("div", "doc-export-menu");
  private lastReportedDirty: boolean | null = null;
  private previewActions = element(
    "div",
    "doc-floating-actions doc-preview-actions",
  );
  readonly shell: PageShell;
  constructor(shell: PageShell) {
    this.shell = shell;
    shell.addExtensions(documentHistory);
    shell.addExtensions(
      Prec.high(syntaxHighlighting(devbarMarkdownHighlightStyle)),
    );
    shell.addExtensions(
      this.language.of(
        markdown({
          codeLanguages: documentLanguages,
        }),
      ),
    );
    shell.view.dom.addEventListener(
      "paste",
      (event) => {
        const file = Array.from(event.clipboardData?.files ?? []).find((item) =>
          item.type.startsWith("image/"),
        );
        if (!file || this.mode !== "markdown" || !this.previewAllowed) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        void this.pasteImage(file);
      },
      true,
    );
    this.toggle = iconButton("preview", () => {
      this.cycleDisplayMode();
    });
    shell.actions.append(this.toggle);
    this.clearButton = iconButton("clear", () => {
      this.clear();
    });
    this.exportButton = element("button", "icon-button icon-exportImage");
    this.exportButton.type = "button";
    setIcon(this.exportButton, "exportImage");
    this.exportButton.setAttribute("aria-haspopup", "menu");
    this.exportButton.setAttribute("popovertarget", "doc-export-menu");
    this.exportMenu.id = "doc-export-menu";
    this.exportMenu.tabIndex = -1;
    this.exportMenu.setAttribute("popover", "auto");
    this.exportMenu.setAttribute("role", "menu");
    this.exportMenu.setAttribute("aria-label", strings.exportDocument);
    const formats = [
      ["pdf", strings.exportPDF],
      ["html", strings.exportHTML],
      ["png", strings.exportPNG],
    ] as const;
    const entries = formats.map(([format, title]) => {
      const button = element("button", "doc-export-item", title);
      button.type = "button";
      button.setAttribute("role", "menuitem");
      button.onclick = () => {
        this.exportMenu.hidePopover();
        void this.export(format);
      };
      return button;
    });
    this.exportMenu.append(...entries);
    this.exportMenu.addEventListener("beforetoggle", () => {
      const anchor = this.previewActions.getBoundingClientRect();
      this.exportMenu.style.right = `${window.innerWidth - anchor.right}px`;
      this.exportMenu.style.bottom = `${window.innerHeight - anchor.top + 6}px`;
    });
    this.exportMenu.addEventListener("toggle", () => {
      if (this.exportMenu.matches(":popover-open")) {
        this.exportMenu.focus({ preventScroll: true });
      }
    });
    this.exportMenu.addEventListener("keydown", (event) => {
      const index = entries.findIndex(
        (entry) => entry === document.activeElement,
      );
      const count = entries.length;
      const next =
        event.key === "ArrowDown"
          ? (index + 1) % count
          : event.key === "ArrowUp"
            ? index < 0
              ? count - 1
              : (index + count - 1) % count
            : event.key === "Home"
              ? 0
              : event.key === "End"
                ? count - 1
                : -1;
      if (next < 0) return;
      event.preventDefault();
      entries[next].focus();
    });
    this.previewActions.append(this.clearButton, this.exportButton);
    shell.content.append(this.previewActions, this.exportMenu);
    shell.preview.classList.add("prose");
    if (typeof ResizeObserver !== "undefined") {
      new ResizeObserver(() => {
        if (
          !this.released &&
          (this.display === "preview" || this.display === "split") &&
          !this.shell.root.hidden
        ) {
          fitMermaidElements(shell.preview);
        }
      }).observe(shell.preview);
    }
    this.closeImage = bindLocalImages(shell.preview, (address) => {
      void post("doc.imageMenu", { address, documentId: this.documentID });
    });
    bindPreviewLinks(
      shell.preview,
      (url) => void post("link.open", { url }),
      () => void post("link.menu", {}),
    );
    shell.view.scrollDOM.addEventListener("scroll", () => {
      this.syncSplitScroll("editor");
    });
    shell.preview.addEventListener("scroll", () => {
      this.syncSplitScroll("preview");
    });
    shell.preview.addEventListener("click", (event) => {
      const button = (event.target as Element).closest<HTMLButtonElement>(
        ".diagram-copy",
      );
      const svg = button?.parentElement?.querySelector("svg");
      if (!button || !svg) return;
      button.disabled = true;
      void svgToPngBase64(svg.outerHTML, this.theme())
        .then(async (pngBase64) => {
          await post("clipboard.writeImage", { pngBase64 });
          setIcon(button, "copied");
          setTimeout(() => setIcon(button, "copy"), 1000);
        })
        .catch(() => {
          shell.updateInfo(strings.imageFailed);
        })
        .finally(() => {
          button.disabled = false;
        });
    });
    shell.onChange = () => {
      const metadata = shell.view.state.field(metadataField);
      this.locked = metadata.locked;
      shell.fileName = metadata.fileName;
      this.mode = metadata.mode;
      queueMicrotask(() => this.setMode(this.mode));
      this.renderKey = "";
      clearTimeout(this.timer);
      if (shell.text === "") {
        this.locked = false;
        queueMicrotask(() => this.setMode("markdown"));
      }
      this.timer = setTimeout(() => {
        if (!this.locked) this.setMode(detectDocMode(shell.text));
        if (this.display === "preview" || this.display === "split")
          void this.render();
      }, 400);
      clearTimeout(this.draftTimer);
      this.draftTimer = setTimeout(() => {
        void this.cacheDraft();
      }, 500);
      this.afterEdit();
    };
    this.shell.setDisplay(this.display);
    this.updateControls();
  }
  private theme() {
    return document.documentElement.dataset.theme === "dark"
      ? ("dark" as const)
      : ("light" as const);
  }
  private syncSplitScroll(origin: "editor" | "preview") {
    if (this.display !== "split") return;
    if (
      origin === "preview" &&
      (this.shell.view.hasFocus || this.previewScrollBlocks > 0)
    )
      return;
    if (this.scrollSource && this.scrollSource !== origin) return;
    const from =
      origin === "editor" ? this.shell.view.scrollDOM : this.shell.preview;
    const to =
      origin === "editor" ? this.shell.preview : this.shell.view.scrollDOM;
    const fromMax = from.scrollHeight - from.clientHeight;
    const toMax = to.scrollHeight - to.clientHeight;
    if (fromMax <= 0 || toMax <= 0) return;
    this.scrollSource = origin;
    to.scrollTop = Math.round((from.scrollTop / fromMax) * toMax);
    requestAnimationFrame(() => {
      if (this.scrollSource === origin) this.scrollSource = null;
    });
  }
  private blockPreviewScroll() {
    this.previewScrollBlocks++;
    return () => {
      // Layout may queue a scroll event after the first frame callback.
      requestAnimationFrame(() => {
        requestAnimationFrame(() => {
          this.previewScrollBlocks--;
        });
      });
    };
  }
  private setMode(mode: DocMode) {
    this.mode = mode;
    const metadata = this.shell.view.state.field(metadataField);
    this.shell.view.dispatch({
      annotations: Transaction.addToHistory.of(false),
      effects: documentMetadata.of({
        ...metadata,
        mode,
        locked: this.locked,
        fileName: this.shell.fileName,
      }),
    });
    if (this.languageMode === mode) return;
    this.languageMode = mode;
    this.shell.view.dispatch({
      effects: this.language.reconfigure(
        mode === "markdown"
          ? markdown({
              codeLanguages: documentLanguages,
            })
          : [],
      ),
    });
    if (this.display === "split") void this.render();
  }
  import(
    text: string,
    fileName: string | null,
    mode?: DocMode,
    documentId: string | null = null,
    savedText?: string,
    display?: DisplayMode,
    modeLocked?: boolean,
  ) {
    this.closeImage?.();
    clearTimeout(this.draftTimer);
    const extension = fileName?.split(".").pop()?.toLowerCase();
    this.previewAllowed =
      fileName === null ||
      ["md", "markdown", "mmd", "mermaid"].includes(extension ?? "");
    if (!this.previewAllowed) this.display = "source";
    else if (display) this.display = display === "source" ? "split" : display;
    this.shell.view.dispatch({
      changes: { from: 0, to: this.shell.view.state.doc.length, insert: text },
      effects: documentMetadata.of({
        mode: mode ?? detectDocMode(text),
        locked: (modeLocked ?? !!mode) && text !== "",
        fileName,
        rawText: text,
      }),
      annotations: isolateHistory.of("full"),
      userEvent: "devbar.import",
    });
    this.locked = (modeLocked ?? !!mode) && text !== "";
    this.setMode(text === "" ? "markdown" : (mode ?? detectDocMode(text)));
    this.languageMode = this.mode;
    this.shell.view.dispatch({
      effects: this.language.reconfigure(
        this.mode === "markdown"
          ? markdown({ codeLanguages: documentLanguages })
          : [],
      ),
    });
    this.shell.fileName = fileName;
    this.savedText = savedText ?? text;
    this.documentID = documentId;
    this.renderKey = "";
    const finishClearingPreview = this.blockPreviewScroll();
    clearDocumentPreview(this.shell.preview);
    finishClearingPreview();
    this.shell.preview.classList.toggle(
      "document-preview-rendering",
      this.shell.preview.classList.contains("document-preview-pending"),
    );
    const revision = ++this.importRevision;
    this.updateControls();
    this.emitMode();
    this.shell.setDisplay(this.display);
    const importedID = this.documentID;
    const notifyLoaded = () => {
      if (this.importRevision !== revision || this.documentID !== importedID)
        return;
      this.shell.preview.classList.remove("document-preview-rendering");
      void post("doc.loaded", { documentId: importedID });
    };
    if (this.display === "preview" || this.display === "split") {
      void this.render().finally(notifyLoaded);
    } else {
      notifyLoaded();
    }
  }
  private updateControls() {
    this.shell.fileDirty = this.dirty();
    this.shell.updateInfo();
    const next = nextDisplayMode(this.display);
    setIcon(
      this.toggle,
      next === "preview" ? "preview" : next === "split" ? "split" : "edit",
    );
    setButtonLabel(
      this.toggle,
      next === "preview"
        ? strings.modePreview
        : next === "split"
          ? strings.modeSplit
          : strings.modeEdit,
    );
    this.toggle.hidden = true; // Mode control lives in the native title bar.
    setButtonLabel(this.clearButton, strings.clear);
    this.exportButton.hidden = !this.previewAllowed;
    if (!this.previewAllowed && this.exportMenu.matches(":popover-open"))
      this.exportMenu.hidePopover();
    setButtonLabel(this.exportButton, strings.exportDocument);
    this.previewActions.hidden = false;
    const dirty = this.dirty();
    if (dirty !== this.lastReportedDirty) {
      this.lastReportedDirty = dirty;
      void post("doc.dirty", { dirty });
    }
  }
  private dirty() {
    return isDirty(this.text(), this.savedText);
  }
  private afterEdit() {
    this.updateControls();
    if (this.display === "split" || this.display === "preview")
      this.schedulePreview();
  }
  private text() {
    const raw = this.shell.view.state.field(metadataField).rawText;
    return sourceText(this.shell.text, raw);
  }
  private updateMetadata() {
    const metadata = this.shell.view.state.field(metadataField);
    this.shell.view.dispatch({
      annotations: Transaction.addToHistory.of(false),
      effects: documentMetadata.of({
        ...metadata,
        mode: this.mode,
        locked: this.locked,
        fileName: this.shell.fileName,
      }),
    });
  }
  setDisplayMode(mode: DisplayMode) {
    if (!this.previewAllowed && mode !== "source") return;
    if (mode === this.display) return;
    this.closeImage?.();
    this.display = mode;
    this.layoutReadyAt = performance.now() + 260;
    this.shell.setDisplay(mode);
    this.updateControls();
    this.shell.onStateChange();
    this.emitMode();
    if (mode === "preview" || mode === "split") void this.render();
  }
  private cycleDisplayMode() {
    if (!this.previewAllowed) return;
    this.closeImage?.();
    this.display = nextDisplayMode(this.display);
    this.layoutReadyAt = performance.now() + 260;
    this.shell.setDisplay(this.display);
    this.updateControls();
    this.shell.onStateChange();
    this.emitMode();
    if (this.display === "preview" || this.display === "split") {
      void this.render();
    }
  }
  private emitMode() {
    void post("doc.mode", {
      mode: this.display,
      text: this.text(),
      docMode: this.mode,
      documentId: this.documentID,
    });
  }
  private schedulePreview() {
    const length = this.shell.text.length;
    const delay = previewDebounceDelay(length);
    const now = performance.now();
    this.previewPendingSince ??= now;
    const maxDelay = Math.max(
      0,
      this.previewPendingSince + previewMaxWait(length) - now,
    );
    clearTimeout(this.previewTimer);
    this.previewTimer = setTimeout(
      () => {
        this.previewTimer = undefined;
        this.previewPendingSince = undefined;
        if (
          !this.released &&
          (this.display === "preview" || this.display === "split")
        )
          void this.render();
      },
      Math.min(delay, maxDelay),
    );
  }
  documentMode() {
    return this.mode;
  }
  private showMessage(message: string) {
    this.shell.updateInfo(message);
    clearTimeout(this.infoTimer);
    this.infoTimer = setTimeout(() => {
      this.shell.updateInfo();
    }, 2600);
  }
  showSaveFailure() {
    this.showMessage(strings.saveFailedDocument);
  }
  private async pasteImage(file: File) {
    if (file.size > 8 * 1024 * 1024) {
      this.showMessage(strings.imageImportFailed);
      return;
    }
    const id = this.documentID;
    try {
      const data = await new Promise<string>((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result).split(",", 2)[1]);
        reader.onerror = reject;
        reader.readAsDataURL(file);
      });
      if (!this.canInsertImage(id)) return;
      const reply = await post("doc.importImage", { data, documentId: id });
      if (typeof reply.path !== "string") throw new Error();
      this.insertImage(reply.path, id);
    } catch {
      this.showMessage(strings.imageImportFailed);
    }
  }
  canInsertImage(id: string | null) {
    return (
      this.documentID === id &&
      this.mode === "markdown" &&
      this.previewAllowed &&
      !this.saveInProgress &&
      this.display !== "preview"
    );
  }
  insertImage(path: string, id: string | null) {
    if (!this.canInsertImage(id)) return false;
    const view = this.shell.view;
    view.dispatch(view.state.replaceSelection(`![](${path})`), {
      userEvent: "input.paste",
      annotations: isolateHistory.of("full"),
    });
    return true;
  }
  rename(name: string, id: string | null) {
    if (this.documentID !== id) return;
    this.shell.fileName = name;
    this.updateMetadata();
    this.updateControls();
  }
  assetReferences(text: string) {
    const references: { path: string; from: number; to: number }[] = [];
    markdown()
      .language.parser.parse(text)
      .iterate({
        enter(node) {
          if (node.name !== "Image") return;
          const url = node.node.getChild("URL");
          if (!url) return;
          const bracketed = text[url.from] === "<" && text[url.to - 1] === ">";
          const from = bracketed ? url.from + 1 : url.from;
          const to = bracketed ? url.to - 1 : url.to;
          const path = text.slice(from, to);
          if (path && !/^(?:[a-z][a-z0-9+.-]*:|\/|#)/i.test(path))
            references.push({ path, from, to });
        },
      });
    return references;
  }
  async save(needsLocation = false) {
    const snapshot = this.text();
    const canSave =
      this.dirty() ||
      (needsLocation && (snapshot.length > 0 || this.shell.fileName !== null));
    if (this.saveInProgress || !canSave) return;
    this.saveInProgress = true;
    this.updateControls();
    let message: string | undefined;
    try {
      const reply = await post("doc.save", {
        text: snapshot,
        documentId: this.documentID,
      });
      if (reply.status === "saved") {
        this.markSaved(
          typeof reply.text === "string" ? reply.text : snapshot,
          typeof reply.fileName === "string"
            ? reply.fileName
            : this.shell.fileName,
          typeof reply.documentId === "string"
            ? reply.documentId
            : this.documentID,
          snapshot,
        );
        this.shell.updateInfo();
      } else if (reply.status === "externalChanged") {
        message = strings.saveExternalChanged;
      } else if (reply.status === "missing") {
        message = strings.saveMissing;
      } else if (reply.status === "failed") {
        message = strings.saveFailedDocument;
      }
    } catch {
      message = strings.saveFailedDocument;
    } finally {
      this.saveInProgress = false;
      this.updateControls();
      if (message) this.showMessage(message);
    }
  }
  clear() {
    this.shell.replace("", "devbar.clear");
    this.locked = false;
    this.setMode("markdown");
  }
  togglePreview() {
    this.cycleDisplayMode();
  }
  setPreviewPending(pending: boolean) {
    this.shell.preview.classList.toggle("document-preview-pending", pending);
  }

  private currentRenderKey() {
    return `${this.documentID}:${this.theme()}:${this.mode}:${this.shell.text}`;
  }
  async render() {
    this.released = false;
    while (performance.now() < this.layoutReadyAt) {
      await new Promise<void>((resolve) =>
        setTimeout(resolve, this.layoutReadyAt - performance.now()),
      );
      if (this.released) return false;
    }
    if (!this.previewAllowed) return false;
    if (!this.locked) this.setMode(detectDocMode(this.shell.text));
    this.shell.preview.classList.toggle(
      "large",
      document.documentElement.dataset.size === "large",
    );
    this.shell.preview.classList.toggle(
      "pure-mermaid",
      this.mode === "mermaid",
    );
    const key = this.currentRenderKey();
    if (key === this.renderKey) return this.pending;
    this.renderKey = key;
    const documentId = this.documentID;
    const finishRenderingPreview = this.blockPreviewScroll();
    const pending: Promise<boolean> = renderDocument(
      this.shell.preview,
      this.text(),
      {
        theme: this.theme(),
        mode: this.mode,
        documentId,
        loadImage: async (address) => {
          const reply = await post("doc.image", {
            address,
            documentId,
          });
          return typeof reply.source === "string" ? reply.source : undefined;
        },
      },
    )
      .then(() => {
        if (this.released || this.pending !== pending || this.renderKey !== key)
          return false;
        for (const diagram of Array.from(
          this.shell.preview.querySelectorAll<HTMLElement>(".mmd"),
        )) {
          if (
            !diagram.querySelector("svg") ||
            diagram.querySelector(".diagram-copy")
          )
            continue;
          const button = iconButton("copy", () => {});
          button.classList.add("diagram-copy");
          diagram.append(button);
        }
        return true;
      })
      .catch(() => {
        if (this.pending === pending && this.renderKey === key) {
          this.renderKey = "";
          this.shell.updateInfo(strings.previewFailed);
        }
        return false;
      })
      .finally(finishRenderingPreview);
    this.pending = pending;
    return pending;
  }
  refresh() {
    if (
      (this.display === "preview" || this.display === "split") &&
      !this.shell.root.hidden
    )
      void this.render();
  }
  private async cacheDraft() {
    const draft = this.state();
    await post("doc.cacheDraft", {
      text: draft.text,
      fileName: draft.fileName ?? null,
      documentId: draft.documentId ?? null,
      docMode: draft.docMode ?? "markdown",
      modeLocked: draft.modeLocked ?? false,
      display: draft.display ?? "preview",
    }).catch(() => {});
  }

  async releaseMemory(): Promise<void> {
    this.closeImage?.();
    if (this.exportMenu.matches(":popover-open")) this.exportMenu.hidePopover();
    clearTimeout(this.draftTimer);
    await this.cacheDraft();
    this.released = true;
    clearTimeout(this.timer);
    clearTimeout(this.previewTimer);
    this.previewPendingSince = undefined;
    clearTimeout(this.infoTimer);
    await this.pending;
    this.shell.preview.replaceChildren();
    this.renderKey = "";
    releaseDocumentPreview(
      this.shell.preview.ownerDocument,
      this.shell.preview,
    );
    releaseMermaidCache();
    await releaseHighlighter();
  }
  async export(format: PreviewExportFormat = "png") {
    if (!this.previewAllowed || this.exportInProgress) return;
    this.exportInProgress = true;
    this.exportButton.disabled = true;
    const restoreSource = this.display === "source";
    if (restoreSource) this.shell.setDisplay("preview");
    try {
      const revision = this.importRevision;
      const ready = await this.render();
      if (
        ready &&
        revision === this.importRevision &&
        this.renderKey === this.currentRenderKey() &&
        !this.shell.root.hidden &&
        !this.released
      )
        await exportPreview(this.shell, undefined, format);
    } catch {
      this.shell.updateInfo(
        format === "png" ? strings.imageFailed : strings.exportFailed,
      );
    } finally {
      this.exportInProgress = false;
      this.exportButton.disabled = false;
      if (restoreSource && this.display === "source")
        this.shell.setDisplay("source");
    }
  }
  documentStatus(textOverride?: string | null) {
    return {
      dirty: isDirty(textOverride ?? this.text(), this.savedText),
      documentId: this.documentID,
      fileName: this.shell.fileName,
    };
  }
  documentText() {
    return this.text();
  }
  markSaved(
    text: string,
    fileName: string | null,
    documentId: string | null,
    original?: string | null,
  ) {
    this.savedText = text;
    if (
      typeof original === "string" &&
      text !== original &&
      this.text() === original
    ) {
      this.shell.view.dispatch({
        changes: {
          from: 0,
          to: this.shell.view.state.doc.length,
          insert: text,
        },
        userEvent: "devbar.save",
      });
    }
    if (fileName !== null) this.shell.fileName = fileName;
    this.documentID = documentId;
    this.updateMetadata();
    this.updateControls();
  }
  state(): DocumentState {
    return {
      ...this.shell.state(),
      view: this.display,
      text: this.text(),
      docMode: this.mode,
      modeLocked: this.locked,
      display: this.display,
      savedText: this.savedText,
      documentId: this.documentID,
    };
  }
  async restore(state: Partial<DocumentState>) {
    clearTimeout(this.draftTimer);
    this.importRevision++;
    this.shell.preview.classList.remove("document-preview-rendering");
    this.shell.restore(state);
    const restoredName = state.fileName ?? null;
    const extension = restoredName?.split(".").pop()?.toLowerCase();
    this.previewAllowed =
      restoredName === null ||
      ["md", "markdown", "mmd", "mermaid"].includes(extension ?? "");
    this.shell.view.dispatch({
      effects: documentMetadata.of({
        mode: state.docMode ?? "markdown",
        locked: state.modeLocked === true && this.shell.text !== "",
        fileName: state.fileName ?? null,
        rawText: state.text,
      }),
    });
    this.locked = state.modeLocked === true && this.shell.text !== "";
    this.setMode(
      this.locked && state.docMode
        ? state.docMode
        : detectDocMode(this.shell.text),
    );
    this.shell.view.dispatch({
      effects: this.language.reconfigure(
        this.mode === "markdown"
          ? markdown({ codeLanguages: documentLanguages })
          : [],
      ),
    });
    const storedDisplay = state.display ?? state.view;
    this.display = !this.previewAllowed
      ? "source"
      : storedDisplay === "source" || storedDisplay === "split"
        ? "split"
        : "preview";
    this.savedText =
      typeof state.savedText === "string"
        ? state.savedText
        : typeof state.text === "string"
          ? state.text
          : "";
    this.documentID =
      typeof state.documentId === "string" ? state.documentId : null;
    this.shell.setDisplay(this.previewAllowed ? this.display : "source");
    this.updateControls();
    this.emitMode();
    if (
      this.previewAllowed &&
      (this.display === "preview" || this.display === "split")
    )
      await this.render();
  }
}
