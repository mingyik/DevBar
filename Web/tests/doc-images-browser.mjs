/* global document */
import assert from "node:assert/strict";
import process from "node:process";
import console from "node:console";
const { chromium } = await import(
  process.env.DEVBAR_PLAYWRIGHT_MODULE ?? "playwright"
);
const browser = await chromium.launch({ headless: true, channel: "chromium" });
let externalRequests = 0;
try {
  const page = await browser.newPage({
    viewport: { width: 420, height: 560 },
    deviceScaleFactor: 2,
  });
  await page.route("**/*", (route) => {
    const url = route.request().url();
    if (url.startsWith("http://127.0.0.1:5173/")) return route.continue();
    if (url.startsWith("devbar:") || url.startsWith("data:"))
      return route.abort();
    externalRequests++;
    return route.abort();
  });
  await page.route("**/image-test", (route) =>
    route.fulfill({
      contentType: "text/html",
      body: '<link rel="stylesheet" href="/src/styles/prose.css"><article class="prose"></article>',
    }),
  );
  await page.goto("http://127.0.0.1:5173/image-test");
  const result = await page.evaluate(async () => {
    const { createMarkdownPreview } = await import("/src/doc/preview.ts");
    const preview = createMarkdownPreview();
    const render = (text) => {
      const root = document.createElement("div");
      root.innerHTML = preview.render(text);
      return root;
    };
    const { localImage } = await import("/src/doc/local-image.ts");
    const graphic =
      '<img src="https://invalid.example/a" alt="图标" width="100" height="24" style="vertical-align:middle;position:fixed" srcset="https://invalid.example/b">';
    const samples = [
      "前" + graphic + "后",
      "- 文 <a href='/'>" + graphic + "</a>",
      "> " + graphic,
      "- " + graphic,
      "|A|\n|---|\n|" + graphic + "|",
      "<a href='/'>" + graphic + "</a>",
    ].map((text) => render(text).querySelector(".external-image"));
    const restored = localImage(samples[0], "data:image/png;base64,AA==");
    const invalid = render(
      '<img src="a.png" width="0" height="9999999" style="vertical-align:99px;background:url(https://invalid.example)">',
    );
    const imageLayout = {
      inline: samples.map((el) => el.classList.contains("image-inline")),
      size: [restored.width, restored.height, restored.dataset.imageAlign],
      unsafe:
        !!invalid.querySelector(
          "[data-image-width],[data-image-height],[data-image-align],[style]",
        ) ||
        samples.some(
          (el) => el.hasAttribute("style") || el.hasAttribute("srcset"),
        ),
    };
    return { imageLayout };
  });
  assert.deepEqual(result.imageLayout, {
    inline: [true, true, false, false, true, false],
    size: [100, 24, "middle"],
    unsafe: false,
  });
  assert.equal(externalRequests, 0);
  console.log("Image layout passed, zero external requests");
} finally {
  await browser.close();
}
