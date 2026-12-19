import { expect, it, vi } from "vitest";
import { createMarkdownPreview } from "../src/doc/preview";
const sanitize = vi.hoisted(() => vi.fn((html: string) => html));
vi.mock("dompurify", () => ({ default: () => ({ sanitize }) }));
it("does not re-sanitize unchanged blocks beyond the FIFO limit", async () => {
  const doc = {
    createElement: () => ({
      innerHTML: "",
      content: { querySelectorAll: () => [] },
    }),
  } as unknown as Document;
  const preview = createMarkdownPreview(doc);
  const source = Array.from({ length: 1000 }, (_, i) => "paragraph " + i).join(
    "\n\n",
  );
  await preview.renderBlocks(source, "dark");
  sanitize.mockClear();
  const updated = await preview.renderBlocks(source + "!", "dark");
  expect(sanitize).toHaveBeenCalledTimes(1);
  expect(updated?.at(-1)?.html).toContain("999!");
  preview.releaseMemory();
  sanitize.mockClear();
  await preview.renderBlocks(source + "!", "dark");
  expect(sanitize).toHaveBeenCalledTimes(1000);
});
