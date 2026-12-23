import type { PageShell } from "../editor/page-shell";
import { post } from "../bridge/client";
import { strings } from "../strings";

export type PreviewExportFormat = "png" | "pdf" | "html";

export type PreviewExportTarget = Pick<
  PageShell,
  "kind" | "preview" | "content" | "info" | "updateInfo" | "fileName"
>;
export function imageDimensions(
  width: number,
  height: number,
  scale = 2,
  kind: PreviewExportTarget["kind"] = "json",
): { width: number; height: number } | null {
  const maximumPixelHeight = kind === "doc" ? 32768 : 16384;
  const w = Math.ceil(width * scale),
    h = Math.ceil(height * scale);
  return w > 0 &&
    h > 0 &&
    w <= 16384 &&
    h <= maximumPixelHeight &&
    w * h <= 64000000
    ? { width: w, height: h }
    : null;
}
export function collectCSS(): string {
  const parts: string[] = [];
  const sheets = document.styleSheets;
  for (let sheetIndex = 0; sheetIndex < sheets.length; sheetIndex += 1) {
    try {
      const rules = sheets[sheetIndex]?.cssRules;
      if (!rules) continue;
      for (let ruleIndex = 0; ruleIndex < rules.length; ruleIndex += 1) {
        const text = rules[ruleIndex]?.cssText;
        if (text) parts.push(text);
      }
    } catch {
      // Stylesheets from another origin are not readable. DevBar's own sheets are.
    }
  }
  return parts.join("\n");
}
export async function exportPreview(
  shell: PreviewExportTarget,
  content?: Node,
  format: PreviewExportFormat = "png",
): Promise<void> {
  const settings = document.documentElement;
  const theme = settings.dataset.theme === "dark" ? "dark" : "light";
  const contrast = settings.dataset.contrast ?? "normal";
  const background = getComputedStyle(settings)
    .getPropertyValue("--snapshot-background")
    .trim();
  const root = document.createElement("div");
  root.className = "snapshot-root snapshot-measure";
  if (shell.kind === "doc") {
    root.classList.add("prose");
    root.classList.toggle("large", settings.dataset.size === "large");
  }
  // A4 width at 96 CSS dpi; PNG is still rendered at 2x.
  root.style.width = `${shell.kind === "doc" ? 794 : shell.content.clientWidth}px`;
  root.append(
    ...(content
      ? [content.cloneNode(true)]
      : Array.from(shell.preview.childNodes, (node) => node.cloneNode(true))),
  );
  for (const button of Array.from(root.querySelectorAll(".diagram-copy")))
    button.remove();
  for (const item of Array.from(root.querySelectorAll(".external-image"))) {
    item.querySelector(".image-load")?.remove();
    item.removeAttribute("data-image-address");
    item.removeAttribute("title");
  }
  document.body.append(root);
  try {
    await document.fonts.ready;
    if (format === "pdf") {
      await Promise.allSettled(
        Array.from(root.querySelectorAll("img"), (image) => image.decode()),
      );
    }
    const width = root.getBoundingClientRect().width,
      height = root.scrollHeight;
    if (
      format === "png" &&
      shell.kind !== "doc" &&
      !imageDimensions(width, height, 2, shell.kind)
    ) {
      shell.updateInfo(strings.imageTooLarge);
      return;
    }
    root.classList.remove("snapshot-measure");
    const result = await post("preview.export", {
      format,
      contrast,
      page: shell.kind,
      fileName: format === "png" ? null : shell.fileName,
      width,
      height,
      html: root.outerHTML,
      css: collectCSS(),
      theme,
      background,
    });
    if (result.status === "saved" && typeof result.path === "string") {
      shell.updateInfo();
    } else
      shell.updateInfo(
        result.status === "tooLarge"
          ? strings.imageTooLarge
          : format === "png"
            ? strings.imageFailed
            : strings.exportFailed,
      );
  } finally {
    root.remove();
  }
}
