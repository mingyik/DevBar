import { strings } from "../strings";

const alignments = new Set([
  "middle",
  "top",
  "bottom",
  "baseline",
  "text-top",
  "text-bottom",
  "sub",
  "super",
]);

export function dimension(value?: string | null) {
  return value && /^[1-9]\d{0,4}$/.test(value) && Number(value) <= 16384
    ? Number(value)
    : undefined;
}

export function alignment(value?: string) {
  return value && alignments.has(value) ? value : undefined;
}

function inlineImage(image: HTMLImageElement) {
  for (let node: Node = image; node.parentNode; node = node.parentNode) {
    const parent = node.parentElement;
    if (parent?.matches("td,th,h1,h2,h3,h4,h5,h6")) return true;
    if (
      Array.from(node.parentNode.childNodes).some(
        (sibling) =>
          sibling !== node &&
          (sibling.nodeType === 3
            ? sibling.textContent?.trim()
            : sibling.nodeType === 1 &&
              !(sibling as Element).matches(
                "br,ul,ol,p,div,blockquote,table,pre,hr,h1,h2,h3,h4,h5,h6",
              )),
      )
    )
      return true;
    if (!parent || parent.matches("p,li,blockquote,div,figure")) break;
  }
  return false;
}

export function imagePlaceholder(image: HTMLImageElement, address: string) {
  const doc = image.ownerDocument;
  const item = doc.createElement("span");
  const inline = inlineImage(image);
  const remote = /^https?:\/\//i.test(address);
  item.className = inline ? "external-image image-inline" : "external-image";
  item.dataset.imageAddress = address;
  item.dataset.imageAlt = image.alt;
  item.title = address;
  const width = dimension(image.getAttribute("width"));
  const height = dimension(image.getAttribute("height"));
  const align = alignment(image.style.verticalAlign);
  if (width) item.dataset.imageWidth = String(width);
  if (height) item.dataset.imageHeight = String(height);
  if (align) item.dataset.imageAlign = align;
  const label = doc.createElement("span");
  label.className = "image-label";
  label.textContent =
    image.alt.trim() ||
    (remote ? strings.remoteImage : strings.localImageMissing);
  item.append(label);
  if (remote && URL.canParse(address)) {
    const host = doc.createElement("span");
    host.className = "image-host";
    host.textContent = new URL(address).host;
    item.append(host);
  }
  return item;
}
