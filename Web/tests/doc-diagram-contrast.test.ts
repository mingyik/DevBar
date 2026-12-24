import { expect, it } from "vitest";
import {
  parseColor,
  contrast,
  composite,
  partitionPaint,
  readableInk,
} from "../src/doc/diagram-contrast";

const color = (s: string) => parseColor(s)!;
const base = color("#333"),
  ink = color("#d3d3d3");
const note = { fill: color("#ffd690"), ink: color("#ccc"), opacity: 0.17 };

it.each(["rgb(235,245,255)", "rgb(255,240,230)"])(
  "keeps the tint and readable nested notes on %s",
  (input) => {
    const original = color(input);
    const paint = partitionPaint(original, base, ink, 1, note)!;
    const mapped = color(paint.fill);
    expect(Math.sign(mapped.r - mapped.b)).toBe(
      Math.sign(original.r - original.b),
    );
    expect(contrast(mapped, ink)).toBeGreaterThanOrEqual(4.5);
    expect(
      contrast(composite(note.fill, mapped, note.opacity), note.ink),
    ).toBeGreaterThanOrEqual(4.5);
    expect(color(paint.stroke).r).toBeGreaterThan(mapped.r);
  },
);
it("only remaps a readable partition if its note loses contrast", () => {
  const mid = color("#505050");
  expect(partitionPaint(mid, base, ink, 1)).toBeUndefined();
  expect(partitionPaint(mid, base, ink, 1, note)).toBeDefined();
  expect(partitionPaint(base, base, ink, 1, note)).toBeUndefined();
  expect(partitionPaint(color("#fff"), base, ink, 0.02, note)).toBeUndefined();
});
it("keeps neutral colors neutral and preserves alpha", () => {
  const result = color(
    partitionPaint(color("rgba(240,240,240,0.8)"), base, ink, 1, note)!.fill,
  );
  expect(result.r).toBe(result.b);
  expect(result.r).toBe(result.g);
  expect(result.a).toBe(0.8);
});
it("parses numeric SVG colors without a DOM and skips unsupported paints", () => {
  expect(color("hsl(240 100% 50% / 50%)")).toEqual(color("rgba(0,0,255,0.5)"));
  expect(color("#abcd")).toEqual(color("#aabbccdd"));
  expect(parseColor("url(#pattern)")).toBeUndefined();
  expect(parseColor("none")).toBeUndefined();
});

it("lightens dark groups for dark ink and preserves readable light tints", () => {
  const text = color("#333"),
    paper = color("#fff"),
    dark = color("rgb(30,40,60)");
  const paint = partitionPaint(dark, paper, text, 1, {
    ink: color("#000"),
    fill: color("#fff5ad"),
    opacity: 0.42,
  })!;
  const mapped = color(paint.fill);
  expect(mapped.b).toBeGreaterThan(mapped.r);
  expect(contrast(mapped, text)).toBeGreaterThanOrEqual(4.5);
  expect(partitionPaint(color("#eef6ff"), paper, text, 1)).toBeUndefined();
});

it("leaves readable pairs and invisible paints untouched", () => {
  expect(readableInk(color("#123456"), color("#eef6ff"))).toBeUndefined();
  expect(readableInk(color("#12345600"), color("#eef6ff"))).toBeUndefined();
  expect(readableInk(color("#8493a6"), color("#fff"), 3)).toBeUndefined();
});
it.each([
  ["#ccc", "#eef6ff"],
  ["#333", "#1e283c"],
  ["#1f2020", "#1f2020"],
  ["#fff", "#8686ff"],
  ["#2c2c2c", "#797d7d"],
])("adjusts insufficient ink %s on %s", (fg, bg) => {
  const paper = color(bg);
  expect(
    contrast(color(readableInk(color(fg), paper)!), paper),
  ).toBeGreaterThanOrEqual(4.5);
});
it("keeps the hue of weak branch strokes", () => {
  const paper = color("#fff");
  const stroke = color(readableInk(color("#dede00"), paper, 3)!);
  expect(stroke.r).toBe(stroke.g);
  expect(stroke.b).toBe(0);
  expect(contrast(stroke, paper)).toBeGreaterThanOrEqual(3);
});
