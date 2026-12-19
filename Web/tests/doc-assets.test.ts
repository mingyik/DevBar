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
