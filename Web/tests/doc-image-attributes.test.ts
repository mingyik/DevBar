import { expect, it } from "vitest";
import { alignment, dimension } from "../src/doc/image-placeholder";
import { localImage } from "../src/doc/local-image";

it("keeps only bounded, positive pixel dimensions", () => {
  expect(dimension("16384")).toBe(16384);
  for (const value of [
    "0",
    "-1",
    "16385",
    "10.5",
    "50%",
    "1e2",
    "10px",
    "1;position:fixed",
  ])
    expect(dimension(value)).toBeUndefined();
});

it("limits vertical alignment to safe keyword values", () => {
  for (const value of [
    "middle",
    "top",
    "bottom",
    "baseline",
    "text-top",
    "text-bottom",
    "sub",
    "super",
  ])
    expect(alignment(value)).toBe(value);
  for (const value of [
    "-10px",
    "inherit",
    "var(--unknown)",
    "middle;display:none",
  ])
    expect(alignment(value)).toBeUndefined();
});

it("restores local image attributes and falls back to MWeb width", () => {
  const placeholder = {
    dataset: {
      imageAlt: "icon-w120",
      imageWidth: "100",
      imageHeight: "24",
      imageAlign: "middle",
    },
    ownerDocument: { createElement: () => ({ dataset: {} }) },
  } as unknown as HTMLElement;
  const source = "data:image/png;base64,AA==";
  expect(localImage(placeholder, source)).toMatchObject({
    width: 100,
    height: 24,
    alt: "icon",
    dataset: { imageAlign: "middle" },
    src: source,
  });
  placeholder.dataset.imageWidth = "200%";
  expect(localImage(placeholder, source).width).toBe(120);
});
