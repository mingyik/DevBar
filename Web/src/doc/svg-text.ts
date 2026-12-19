let measureContext: CanvasRenderingContext2D | null | undefined;

export function measureWithFallback(
  text: string,
  fontSize: number,
  fontFamily: string,
  measureText?: (text: string, fontSize: number) => number,
): number {
  if (measureText) return measureText(text, fontSize);
  if (typeof document !== "undefined") {
    if (measureContext === undefined)
      measureContext = document.createElement("canvas").getContext("2d");
    if (measureContext) {
      measureContext.font = `${fontSize}px ${fontFamily}`;
      return measureContext.measureText(text).width;
    }
  }
  let width = 0;
  for (const char of Array.from(text))
    width += char.charCodeAt(0) > 0x2e7f ? fontSize : fontSize * 0.58;
  return width;
}
export function escapeXml(text: string): string {
  return text
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}
