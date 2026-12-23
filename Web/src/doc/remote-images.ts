import { BoundedTextCache } from "../bounded-text-cache";
import { post } from "../bridge/client";
import { strings } from "../strings";
import { localImage } from "./local-image";

export class RemoteImages {
  private cache = new BoundedTextCache(64, 64 * 1024 * 1024);
  private pending = new Set<string>();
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
    this.cache.clear();
  }

  refresh(failed?: string) {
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
          if (event.isTrusted && this.enabled() && this.root.contains(item))
            void this.load(address);
        };
      }
      const busy = this.pending.has(address);
      button.disabled = busy;
      if (busy || failed === address || !button.textContent) {
        const label = busy
          ? strings.loadingImage
          : failed === address
            ? strings.retryImage
            : strings.loadImage;
        button.textContent =
          inline && label === strings.loadImage ? "↓" : label;
        button.setAttribute("aria-label", label + " " + new URL(address).host);
      }
    }
  }

  private async load(address: string) {
    if (this.pending.has(address)) return;
    const generation = this.generation;
    this.pending.add(address);
    this.refresh();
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
      if (generation === this.generation) this.cache.set(address, source);
    } catch {
      // A rejected bridge call or decode leaves a retry control in place.
    } finally {
      if (generation === this.generation) {
        this.pending.delete(address);
        this.refresh(address);
      }
    }
  }
}
