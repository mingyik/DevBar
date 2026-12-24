import { parseColor, contrast } from "../src/doc/diagram-contrast";
import light from "../src/theme/shiki-devbar-light.json";
import { expect, it } from "vitest";
import { highlightCode, getHighlighter, languages } from "../src/doc/highlight";
it("reuses one highlighter", async () =>
  expect(await getHighlighter()).toBe(await getHighlighter()));
it.each(["js", "ts", "sh", "bash", "zsh", "yml", "md", "py", "kt"])(
  "alias %s",
  async (lang) =>
    expect(await highlightCode("const x = 1", lang, "light")).toContain(
      'class="shiki',
    ),
);
it("unknown language falls back with escaped source", async () =>
  expect(
    await highlightCode("<img onerror=x>", "not-a-language", "light"),
  ).toBe('<pre class="code plain"><code>&lt;img onerror=x&gt;</code></pre>'));
it("uses Tomorrow in dark mode and Yosemite in light mode", async () => {
  expect(await highlightCode('const x = "a"; // c', "js", "dark")).toContain(
    "devbar-tomorrow-dark",
  );
  expect(await highlightCode('const x = "a"; // c', "js", "light")).toContain(
    "devbar-yosemite-light",
  );
  expect(await highlightCode('const x = "a"; // c', "js", "dark")).not.toBe(
    await highlightCode('const x = "a"; // c', "js", "light"),
  );
});

it.each(languages)("supported language %s", async (lang) => {
  expect(await highlightCode("value = 1", lang, "light")).toContain(
    'class="shiki',
  );
});

it("keeps light Shiki tokens readable against the actual code surface", async () => {
  const html = await highlightCode(
    'const fn = (x:number) => x + 1; console.log("OK"); // comment',
    "ts",
    "light",
  );
  const inks = Array.from(html.matchAll(/style="color:([^;"]+)/g), (m) => m[1]);
  expect(new Set(inks).size).toBeGreaterThan(3);
  for (const ink of inks)
    expect(
      contrast(
        parseColor(ink)!,
        parseColor(light.colors["editor.background"])!,
      ),
    ).toBeGreaterThanOrEqual(4.5);
});
