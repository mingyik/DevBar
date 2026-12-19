import { markdown } from "@codemirror/lang-markdown";
import type { Text } from "@codemirror/state";
import type { EditorView } from "@codemirror/view";

const parser = markdown().language.parser;

export function imageReferences(text: string) {
  const refs: {
    path: string;
    from: number;
    to: number;
    start: number;
    end: number;
    altEnd: number;
  }[] = [];
  parser.parse(text).iterate({
    enter(node) {
      if (node.name !== "Image") return;
      const url = node.node.getChild("URL");
      const close = node.node.getChildren("LinkMark")[1];
      if (!url || !close || text[close.from] !== "]") return;
      const bracketed = text[url.from] === "<" && text[url.to - 1] === ">";
      const from = bracketed ? url.from + 1 : url.from;
      const to = bracketed ? url.to - 1 : url.to;
      const path = text.slice(from, to);
      if (path && !/^(?:[a-z][a-z0-9+.-]*:|\/|#)/i.test(path))
        refs.push({
          path,
          from,
          to,
          start: node.from,
          end: node.to,
          altEnd: close.from,
        });
    },
  });
  return refs;
}

export function imageWidthChange(
  text: string,
  ref: ReturnType<typeof imageReferences>[number],
  width: number,
) {
  const suffix = /-w[1-9]\d{0,4}$/.exec(text.slice(ref.start + 2, ref.altEnd));
  return {
    from: ref.altEnd - (suffix?.[0].length ?? 0),
    to: ref.altEnd,
    insert: width ? "-w" + width : "",
  };
}

export function imageInsertion(
  doc: Text,
  from: number,
  to: number,
  paths: string[],
) {
  const before = doc.sliceString(doc.lineAt(from).from, from);
  const after = doc.sliceString(to, doc.lineAt(to).to);
  const block = paths.length > 1 || from === to;
  const prefix =
    block && before.trim() && !/^\s*(?:>|[-*+]|\d+\.)\s+$/.test(before)
      ? "\n\n"
      : "";
  const suffix = block && after.trim() ? "\n\n" : "";
  const insert =
    prefix + paths.map((path) => `![](${path})`).join("\n\n") + suffix;
  return {
    changes: { from, to, insert },
    selection: { anchor: from + insert.length },
  };
}

export function imageDropPosition(view: EditorView, x: number, y: number) {
  const rect = view.scrollDOM.getBoundingClientRect();
  if (x < rect.left || x > rect.right || y < rect.top || y > rect.bottom)
    return null;
  return view.posAtCoords({ x, y }, false);
}

export function showImageCaret(view: EditorView, pos: number | null) {
  const existing = document.querySelector<HTMLElement>(".doc-image-caret");
  const rect = pos === null ? null : view.coordsAtPos(pos);
  if (!rect) {
    existing?.remove();
    return;
  }
  const caret = existing ?? document.createElement("div");
  caret.className = "doc-image-caret";
  caret.style.left = rect.left + "px";
  caret.style.top = rect.top + "px";
  caret.style.height = rect.bottom - rect.top + "px";
  if (!existing) document.body.append(caret);
}
