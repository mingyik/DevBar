import { expect, it, vi, afterEach } from "vitest";
import { createHighlighterCore } from "shiki/core";
import {
  getHighlighter,
  highlightCode,
  releaseHighlighter,
} from "../src/doc/highlight";

vi.mock("shiki/core", { spy: true });
afterEach(async () => {
  await releaseHighlighter();
  vi.restoreAllMocks();
  vi.clearAllMocks();
});
it("skips Shiki for unsupported and unlabelled fences", async () => {
  for (const lang of ["", "text", "unknown"])
    expect(await highlightCode("<x>", lang, "dark")).toContain("&lt;x&gt;");
  expect(createHighlighterCore).not.toHaveBeenCalled();
});
it("loads only the requested grammar once across aliases and reloads after disposal", async () => {
  const core = await getHighlighter();
  expect(core.getLoadedLanguages()).toEqual([]);
  const load = vi.spyOn(core, "loadLanguage");
  const results = await Promise.all(
    ["ts", "typescript", "TS"].map((l) =>
      highlightCode("const x=1", l, "light"),
    ),
  );
  expect(results.every((html) => html.includes("shiki"))).toBe(true);
  expect(load).toHaveBeenCalledOnce();
  expect(core.getLoadedLanguages()).toContain("typescript");
  expect(core.getLoadedLanguages()).not.toContain("swift");
  await releaseHighlighter();
  expect(await highlightCode("const x=1", "ts", "light")).toBe(results[0]);
  expect(createHighlighterCore).toHaveBeenCalledTimes(2);
});
it("does not cache a superseded language load", async () => {
  const old = highlightCode("let x=1", "swift", "dark");
  await releaseHighlighter();
  expect(await old).toContain("code plain");
  expect(await highlightCode("let x=1", "swift", "dark")).toContain("shiki");
});

it("keeps the original source on grammar failure and permits a retry", async () => {
  const core = await getHighlighter();
  vi.spyOn(core, "loadLanguage").mockRejectedValueOnce(
    new Error("unavailable"),
  );
  const warning = vi.spyOn(console, "warn").mockImplementation(() => {});
  expect(await highlightCode("<x>", "swift", "dark")).toContain("&lt;x&gt;");
  expect(warning).toHaveBeenCalledOnce();
  expect(await highlightCode("<x>", "swift", "dark")).toContain("shiki");
});
