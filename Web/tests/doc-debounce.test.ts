import { expect, it } from "vitest";
import { previewDebounceDelay, previewMaxWait } from "../src/doc/page";

it("short documents preview quickly without losing a readable debounce window", () => {
  expect(previewDebounceDelay(0)).toBe(30);
  expect(previewDebounceDelay(104)).toBe(32);
  expect(previewMaxWait(104)).toBe(120);
  expect(previewDebounceDelay(104)).toBeLessThan(140);
});

it("long documents use a larger but bounded debounce and max wait", () => {
  expect(previewDebounceDelay(24_819)).toBe(85);
  expect(previewDebounceDelay(100_000)).toBe(85);
  expect(previewMaxWait(24_819)).toBe(240);
  expect(previewMaxWait(100_000)).toBe(240);
  expect(previewDebounceDelay(24_819)).toBeGreaterThan(
    previewDebounceDelay(104),
  );
});
