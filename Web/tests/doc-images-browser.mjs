/* global document, window */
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
  await page.evaluate(async () => {
    const { RemoteImages } = await import("/src/doc/remote-images.ts");
    const { renderDocument } = await import("/src/doc/document.ts");
    const { exportPreview } = await import("/src/preview/export.ts");
    const root = document.querySelector("article");
    const images = new RemoteImages(
      root,
      () => "doc-a",
      () => true,
    );
    window.calls = [];
    window.exports = [];
    window.webkit = {
      messageHandlers: {
        devbar: {
          postMessage: async (raw) => {
            const { type, payload } = JSON.parse(raw);
            if (type === "preview.export") {
              window.exports.push(payload);
              return '{"status":"saved"}';
            }
            window.calls.push([type, payload.documentId, payload.address]);
            if (window.calls.length === 1) return '{"status":"timeout"}';
            return JSON.stringify({
              source:
                "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=",
            });
          },
        },
      },
    };
    window.redraw = async (prefix, reset = false) => {
      if (reset) images.clear();
      await renderDocument(
        root,
        prefix +
          ' <a href="https://invalid.example/link"><img src="https://invalid.example/logo" width="100" height="24" style="vertical-align:middle" alt="图标"></a> 后\n\n![未加载](https://invalid.example/other?secret=1)\n\n![禁止](http://invalid.example/a)',
        {
          theme: "light",
          mode: "markdown",
          documentId: reset ? "doc-b" : "doc-a",
          loadImage: async () => {
            throw new Error("unexpected local load");
          },
        },
      );
      images.refresh();
    };
    window.capture = async () => {
      for (const format of ["html", "pdf", "png"])
        await exportPreview(
          { kind: "doc", preview: root, updateInfo() {} },
          undefined,
          format,
        );
    };
    await window.redraw("前");
    root.querySelector(".image-load").click();
  });
  assert.equal(await page.locator(".image-load").count(), 2);
  assert.deepEqual(await page.evaluate(() => window.calls), []);
  const chip = page.locator(".image-inline");
  await chip.click();
  await page.waitForFunction(
    () =>
      document.querySelector(".image-inline button")?.textContent === "重试",
  );
  await chip.locator("button").click();
  await page.waitForSelector(".remote-image-loaded img");
  await page.evaluate(() => window.redraw("编辑"));
  assert.deepEqual(
    await page
      .locator(".remote-image-loaded img")
      .evaluate((img) => [
        img.width,
        img.height,
        window.getComputedStyle(img).verticalAlign,
      ]),
    [100, 24, "middle"],
  );
  await page.evaluate(() => window.capture());
  const exports = await page.evaluate(() => window.exports);
  assert.deepEqual(
    exports.map((entry) => entry.format),
    ["html", "pdf", "png"],
  );
  for (const { html } of exports) {
    assert.match(html, /data:image\/png;base64,/);
    assert.match(html, /未加载/);
    assert.doesNotMatch(html, /secret=1|image-load"|src="https?:/);
  }
  await page.evaluate(() => window.redraw("切换", true));
  assert.equal(await page.locator(".remote-image-loaded").count(), 0);
  assert.deepEqual(
    await page.evaluate(() => window.calls),
    Array(2).fill(["doc.remoteImage", "doc-a", "https://invalid.example/logo"]),
  );
  assert.equal(externalRequests, 0);
  console.log("Image layout passed, zero external requests");
} finally {
  await browser.close();
}
