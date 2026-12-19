import { EditorState } from "@codemirror/state";
import { history, undo } from "@codemirror/commands";
import {
  imageInsertion,
  imageReferences,
  imageWidthChange,
} from "../src/doc/image-edit";

import { expect, it } from "vitest";
import { DocPage } from "../src/doc/page";
it("collects image destinations with exact UTF-16 ranges, ignoring links, code and remote images", () => {
  const text = [
    "🌿 ![图-w120](media/12/a%20b.png)",
    "![](<图 片.png> 'title')",
    "![](assets/img.png)",
    "[链接](media/link.png)",
    "`![](assets/code.png)`",
    "![](https://example.invalid/x.png)",
    "![](data:image/png;base64,abc)",
    "![](/tmp/abs.png)",
  ].join("\n\n");
  const refs = DocPage.prototype.assetReferences(text);
  expect(refs.map((r) => r.path)).toEqual([
    "media/12/a%20b.png",
    "图 片.png",
    "assets/img.png",
  ]);
  for (const ref of refs) expect(text.slice(ref.from, ref.to)).toBe(ref.path);
});

it("inserts multiple pictures in order as one undoable change", () => {
  let state = EditorState.create({ doc: "前后", extensions: [history()] });
  state = state.update(
    imageInsertion(state.doc, 1, 1, ["a.png", "b.png"]),
  ).state;
  expect(state.doc.toString()).toBe("前\n\n![](a.png)\n\n![](b.png)\n\n后");
  expect(
    undo({
      state,
      dispatch: (tr) => {
        state = tr.state;
      },
    }),
  ).toBe(true);
  expect(state.doc.toString()).toBe("前后");
});
it("changes only the selected duplicate's width and preserves its title, alt and path", () => {
  const text = '![🌿](a.png) ![图-w100](<a.png> "title")';
  const ref = imageReferences(text)[1]!;
  const apply = (width: number) =>
    EditorState.create({ doc: text })
      .update({ changes: imageWidthChange(text, ref, width) })
      .state.doc.toString();
  expect(apply(280)).toBe(text.replace("w100", "w280"));
  expect(apply(0)).toBe(text.replace("-w100", ""));
  expect(text.slice(ref.start, ref.end)).toBe('![图-w100](<a.png> "title")');
  expect(text.slice(0, ref.from) + "b.png" + text.slice(ref.to)).toBe(
    text.replace("<a.png>", "<b.png>"),
  );
});
it("preserves inline selection and list markers", () => {
  const doc = EditorState.create({ doc: "- abc" }).doc;
  expect(imageInsertion(doc, 2, 5, ["a.png"]).changes.insert).toBe(
    "![](a.png)",
  );
  expect(imageInsertion(doc, 2, 2, ["b.png"]).changes.insert).toBe(
    "![](b.png)\n\n",
  );
});
