import { expect, it, vi } from "vitest";
import MarkdownIt from "markdown-it";
import { createBlockParser } from "../src/doc/preview";
function parser() {
  const md = new MarkdownIt({
    html: true,
    linkify: false,
    typographer: false,
    breaks: false,
  });
  const spy = vi.spyOn(md, "parse");
  return { ...createBlockParser(md), spy };
}
it("parses only edited isolated paragraphs while preserving code and lists", () => {
  const p = parser();
  const a = "首段\n\n- list\n\n~~~js\nhello\n~~~\n\nend";
  const b = a.replace("首段", "新的 **段落**").replace("end", "changed");
  p.parse(a);
  p.spy.mockClear();
  expect(p.parse(b)).toEqual(parser().parse(b));
  expect(p.spy.mock.calls.map(([text]) => text)).toEqual([
    "新的 **段落**",
    "changed",
  ]);
  p.clear();
  p.parse(b);
  expect(p.spy.mock.calls.at(-1)?.[0]).toBe(b);
});
it.each([
  ["old\n\nnext", "# heading\n\nnext"],
  ["old\n\nnext", "- item\n\nnext"],
  ["a\nb", "a\nchanged"],
  ["a\n\n[x]: /old", "link [x]\n\n[x]: /old"],
  ["~~~\na\n~~~", "~~~\nb\n~~~"],
  ["a\n\ntext", "a\n\nnew\nline"],
  ["a\n\ntext", "a\n\n<div>html</div>"],
])("falls back to the full parser for structural changes to %s", (a, b) => {
  const p = parser();
  p.parse(a);
  expect(p.parse(b)).toEqual(parser().parse(b));
  expect(p.spy.mock.calls.at(-1)?.[0]).toBe(b);
});

it("keeps all Markdown inside nested HTML containers across edits", () => {
  const p = parser();
  const source =
    "intro\n\n<details>\n<summary>summary</summary>\n\n**body**\n\n</details>\n\nend";
  for (const text of [
    source,
    source.replace("intro", "updated").replace("body", "changed"),
  ]) {
    const blocks = p.parse(text);
    expect(blocks).toHaveLength(1);
    expect(blocks[0].raw).toMatch(
      /<details>[\s\S]*<strong>.+<\/strong>[\s\S]*<\/details>/,
    );
    expect(blocks[0].raw).toContain("<p>end</p>");
  }
});

it("reparses each edited multiline paragraph once including spanning emphasis", () => {
  const p = parser();
  const source = "intro\n\n第一行 **强调\n第二行** 内容\n末行\n\n- tail";
  p.parse(source);
  p.spy.mockClear();
  const updated = source.replace("强调", "修改").replace("内容", "更多");
  expect(p.parse(updated)).toEqual(parser().parse(updated));
  expect(p.spy.mock.calls.map(([text]) => text)).toEqual([
    "第一行 **修改\n第二行** 更多\n末行",
  ]);
});
it("rebuilds the document when a multiline edit completes a reference definition", () => {
  const p = parser();
  p.parse("[ref]:\nold value\nbody\n\n[ref]");
  const next = "[ref]:\nnew\nbody\n\n[ref]";
  expect(p.parse(next)).toEqual(parser().parse(next));
  expect(p.spy.mock.calls.at(-1)?.[0]).toBe(next);
});
