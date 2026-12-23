import { alignment, dimension } from "./image-placeholder";
import { strings } from "../strings";

const addresses = new WeakMap<HTMLImageElement, string>();

export function localImage(placeholder: HTMLElement, source: string) {
  const image = placeholder.ownerDocument.createElement("img");
  const alt = placeholder.dataset.imageAlt ?? "";
  const size = /-w([1-9]\d{0,4})$/.exec(alt);
  image.alt = size ? alt.slice(0, size.index) : alt;
  const width =
    dimension(placeholder.dataset.imageWidth) ?? dimension(size?.[1]);
  const height = dimension(placeholder.dataset.imageHeight);
  const align = alignment(placeholder.dataset.imageAlign);
  if (width) image.width = width;
  if (height) image.height = height;
  if (align) image.dataset.imageAlign = align;
  addresses.set(image, placeholder.dataset.imageAddress?.trim() ?? "");
  image.src = source;
  return image;
}

export function bindLocalImages(
  root: HTMLElement,
  menu: (
    address: string,
    index: number,
    count: number,
    naturalWidth: number,
  ) => void,
) {
  let original: HTMLImageElement | undefined;
  let viewer: HTMLDialogElement | undefined;
  function context(event: MouseEvent) {
    if (!(event.target instanceof HTMLImageElement)) return;
    const address = addresses.get(event.target);
    if (!address || /^https:/i.test(address)) return;
    event.preventDefault();
    const matches = Array.from(root.querySelectorAll("img")).filter(
      (img) => addresses.get(img) === address,
    );
    const target = viewer ? original : event.target;
    menu(
      address,
      target ? matches.indexOf(target) : -1,
      matches.length,
      event.target.naturalWidth,
    );
  }
  root.addEventListener("contextmenu", context);
  root.addEventListener("click", (event) => {
    const target = event.target;
    if (!(target instanceof HTMLImageElement) || target.closest("a") || viewer)
      return;
    const address = addresses.get(target);
    if (!address) return;
    const dialog = document.createElement("dialog");
    dialog.className = "doc-image-viewer";
    dialog.setAttribute("aria-label", target.alt || strings.imagePreview);
    const close = document.createElement("button");
    close.textContent = strings.closeImage;
    close.onclick = () => dialog.close();
    const area = document.createElement("div");
    const image = new Image();
    image.alt = target.alt;
    image.src = target.src;
    addresses.set(image, address);
    image.onclick = () => image.classList.toggle("original");
    area.onclick = (e) => {
      if (e.target === area) dialog.close();
    };
    area.append(image);
    dialog.append(close, area);
    dialog.addEventListener("contextmenu", context);
    dialog.onclose = () => {
      dialog.remove();
      if (viewer === dialog) {
        viewer = undefined;
        original = undefined;
      }
    };
    document.body.append(dialog);
    original = target;
    viewer = dialog;
    dialog.showModal();
  });
  return () => viewer?.close();
}
