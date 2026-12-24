import { BoundedTextCache } from "../bounded-text-cache";
import { post } from "../bridge/client";
import { strings } from "../strings";
import { localImage } from "./local-image";

export class RemoteImages {
  private static readonly maxConcurrent = 3;
  private cache = new BoundedTextCache(64, 64 * 1024 * 1024);
  private pending = new Set<string>();
  private queued: string[] = [];
  private failed = new Set<string>();
  private generation = 0;

  private root: HTMLElement;
  private documentId: () => string | null;
  private enabled: () => boolean;

  constructor(
    root: HTMLElement,
    documentId: () => string | null,
    enabled: () => boolean,
  ) {
    this.root = root;
    this.documentId = documentId;
    this.enabled = enabled;
  }

  clear() {
    this.generation++;
    this.pending.clear();
    this.queued = [];
    this.failed.clear();
    this.cache.clear();
  }

  refresh() {
    const canAutoLoad = this.enabled();
    for (const item of Array.from(
      this.root.querySelectorAll<HTMLElement>(
        ".external-image[data-image-address]",
      ),
    )) {
      const address = item.dataset.imageAddress!;
      if (!/^https:\/\//i.test(address) || !URL.canParse(address)) continue;
      const source = this.cache.get(address);
      if (source) {
        // Keep the wrapper node in the incremental renderer's block list.
        const image = localImage(item, source);
        item.className = "remote-image-loaded";
        item.removeAttribute("title");
        for (const key of Object.keys(item.dataset)) delete item.dataset[key];
        item.replaceChildren(image);
        item.onclick = null;
        continue;
      }
      const inline = item.classList.contains("image-inline");
      let button = item.querySelector("button");
      if (!button) {
        button = document.createElement("button");
        button.type = "button";
        button.className = "image-load";
        item.append(button);
        item.onclick = (event) => {
          if (!inline && event.target !== button) return;
          event.preventDefault();
          event.stopPropagation();
          if (event.isTrusted && this.enabled() && this.root.contains(item)) {
            this.failed.delete(address);
            this.enqueue(address);
          }
        };
      }
      if (
        canAutoLoad &&
        !this.failed.has(address) &&
        !this.pending.has(address) &&
        !this.queued.includes(address)
      ) {
        this.enqueue(address, false);
      }
      const busy = this.pending.has(address) || this.queued.includes(address);
      const isFailed = this.failed.has(address);
      button.disabled = busy;
      const label = busy
        ? strings.loadingImage
        : isFailed
          ? strings.retryImage
          : strings.loadImage;
      const nextText = inline && label === strings.loadImage ? "↓" : label;
      if (button.textContent !== nextText) {
        button.textContent = nextText;
        button.setAttribute("aria-label", label + " " + new URL(address).host);
      }
    }
  }

  private enqueue(address: string, renderNow = true) {
    if (this.pending.has(address) || this.queued.includes(address)) return;
    this.queued.push(address);
    this.pump();
    if (renderNow) this.refresh();
  }

  private pump() {
    while (
      this.pending.size < RemoteImages.maxConcurrent &&
      this.queued.length > 0
    ) {
      const next = this.queued.shift()!;
      void this.load(next);
    }
  }

  private async load(address: string) {
    if (this.pending.has(address)) return;
    const generation = this.generation;
    this.pending.add(address);
    this.refresh();
    let loaded = false;
    try {
      const { source } = await post("doc.remoteImage", {
        address,
        documentId: this.documentId(),
      });
      if (
        generation !== this.generation ||
        typeof source !== "string" ||
        !/^data:image\/(png|jpeg|gif|webp|heic|bmp|tiff);base64,/i.test(source)
      )
        return;
      const image = new Image();
      image.src = source;
      await image.decode();
      if (generation === this.generation) {
        this.cache.set(address, source);
        this.failed.delete(address);
        loaded = true;
      }
    } catch {
      // A rejected bridge call or decode leaves a retry control in place.
    } finally {
      if (generation === this.generation) {
        if (!loaded) this.failed.add(address);
        this.pending.delete(address);
        this.pump();
        this.refresh();
      }
    }
  }
}
