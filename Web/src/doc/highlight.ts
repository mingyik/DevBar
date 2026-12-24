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
const loaders = {
  json: () => import("@shikijs/langs/json"),
  javascript: () => import("@shikijs/langs/javascript"),
  typescript: () => import("@shikijs/langs/typescript"),
  swift: () => import("@shikijs/langs/swift"),
  python: () => import("@shikijs/langs/python"),
  go: () => import("@shikijs/langs/go"),
  java: () => import("@shikijs/langs/java"),
  kotlin: () => import("@shikijs/langs/kotlin"),
  sql: () => import("@shikijs/langs/sql"),
  shellscript: () => import("@shikijs/langs/shellscript"),
  yaml: () => import("@shikijs/langs/yaml"),
  html: () => import("@shikijs/langs/html"),
  css: () => import("@shikijs/langs/css"),
  diff: () => import("@shikijs/langs/diff"),
  markdown: () => import("@shikijs/langs/markdown"),
};
type Language = keyof typeof loaders;
export const languages = Object.keys(loaders);
const loadedLangs = new Set<Language>();
const loadingLangs = new Map<Language, Promise<void>>();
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
    langs: [],
    engine: createJavaScriptRegexEngine(),
  }));
}
function ensureLanguage(
  lang: Language,
  owner: ReturnType<typeof getHighlighter>,
) {
  if (loadedLangs.has(lang)) return;
  const existing = loadingLangs.get(lang);
  if (existing) return existing;
  const work = Promise.all([owner, loaders[lang]()])
    .then(async ([renderer, grammar]) => {
      if (owner !== highlighter) return;
      await renderer.loadLanguage(grammar.default);
      if (owner === highlighter) loadedLangs.add(lang);
    })
    .finally(() => {
      if (owner === highlighter) loadingLangs.delete(lang);
    });
  loadingLangs.set(lang, work);
  return work;
}
export async function releaseHighlighter(): Promise<void> {
  const current = highlighter;
  highlighter = undefined;
  loadedLangs.clear();
  loadingLangs.clear();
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
  let owner: typeof highlighter;
  try {
    owner = getHighlighter();
    await ensureLanguage(lang as Language, owner);
    const renderer = await owner;
    if (owner !== highlighter) return plain();
    const html = renderer.codeToHtml(text, {
      lang,
      theme: themeNames[theme],
      colorReplacements: theme === "light" ? lightReplacements : undefined,
    });
    codeCache.set(key, html);
    return html;
  } catch {
    if (owner === highlighter && !warned) {
      console.warn("代码高亮不可用，已显示原文");
      warned = true;
    }
    return plain();
  }
}
