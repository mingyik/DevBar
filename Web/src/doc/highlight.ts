import { parseColor, readableInk } from "./diagram-contrast";
import { createHighlighterCore } from "shiki/core";
import { createJavaScriptRegexEngine } from "shiki/engine/javascript";
import type { ThemeInput } from "shiki";
import light from "../theme/shiki-devbar-light.json";
import dark from "../theme/shiki-devbar-dark.json";
import { BoundedTextCache } from "../bounded-text-cache";
export type Theme = "light" | "dark";
const aliases: Record<string, string> = {
  js: "javascript",
  ts: "typescript",
  sh: "shellscript",
  bash: "shellscript",
  zsh: "shellscript",
  yml: "yaml",
  md: "markdown",
  py: "python",
  kt: "kotlin",
};
export const languages = [
  "json",
  "javascript",
  "typescript",
  "swift",
  "python",
  "go",
  "java",
  "kotlin",
  "sql",
  "shellscript",
  "yaml",
  "html",
  "css",
  "diff",
  "markdown",
];
const themeNames: Record<Theme, string> = {
  light: "devbar-yosemite-light",
  dark: "devbar-tomorrow-dark",
};
// Keep generated token themes intact. Resolve replacements once per palette.
function tokenContrast(palette: typeof light) {
  const paper = parseColor(palette.colors["editor.background"]);
  const replacements: Record<string, string> = {};
  if (paper)
    for (const { settings } of palette.tokenColors) {
      const ink = parseColor(settings.foreground);
      const next = ink && readableInk(ink, paper);
      if (next) replacements[settings.foreground.toLowerCase()] = next;
    }
  return replacements;
}
const lightReplacements = tokenContrast(light);
let highlighter: ReturnType<typeof createHighlighterCore> | undefined;
const codeCache = new BoundedTextCache(128, 8 * 1024 * 1024);
let warned = false;
export function getHighlighter() {
  return (highlighter ??= createHighlighterCore({
    themes: [light as ThemeInput, dark as ThemeInput],
    langs: [
      import("@shikijs/langs/json"),
      import("@shikijs/langs/javascript"),
      import("@shikijs/langs/typescript"),
      import("@shikijs/langs/swift"),
      import("@shikijs/langs/python"),
      import("@shikijs/langs/go"),
      import("@shikijs/langs/java"),
      import("@shikijs/langs/kotlin"),
      import("@shikijs/langs/sql"),
      import("@shikijs/langs/shellscript"),
      import("@shikijs/langs/yaml"),
      import("@shikijs/langs/html"),
      import("@shikijs/langs/css"),
      import("@shikijs/langs/diff"),
      import("@shikijs/langs/markdown"),
    ],
    engine: createJavaScriptRegexEngine(),
  }));
}
export async function releaseHighlighter(): Promise<void> {
  const current = highlighter;
  highlighter = undefined;
  codeCache.clear();
  warned = false;
  if (current) await current.then((loaded) => loaded.dispose()).catch(() => {});
}
function escape(text: string) {
  return text
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;");
}
export async function highlightCode(
  text: string,
  language: string,
  theme: Theme,
): Promise<string> {
  const lang = aliases[language.toLowerCase()] ?? language.toLowerCase();
  const plain = () =>
    `<pre class="code plain"><code>${escape(text)}</code></pre>`;
  if (!languages.includes(lang)) return plain();
  const key = JSON.stringify([theme, lang, text]);
  const cached = codeCache.get(key);
  if (cached !== undefined) return cached;
  try {
    const renderer = await getHighlighter();
    const html = renderer.codeToHtml(text, {
      lang,
      theme: themeNames[theme],
      colorReplacements: theme === "light" ? lightReplacements : undefined,
    });
    codeCache.set(key, html);
    return html;
  } catch {
    if (!warned) {
      console.warn("代码高亮不可用，已显示原文");
      warned = true;
    }
    return plain();
  }
}
