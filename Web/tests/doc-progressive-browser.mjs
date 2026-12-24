/* global document, window, URL */
import assert from "node:assert/strict";
import process from "node:process";
import console from "node:console";
const { chromium } = await import(
  process.env.DEVBAR_PLAYWRIGHT_MODULE ?? "playwright"
);
const browser = await chromium.launch({ channel: "chromium", headless: true });
const origin = "http://127.0.0.1:5173";
try {
  for (const action of ["png", "pdf", "html", "replace", "release"]) {
    const page = await browser.newPage();
    const exporting = ["png", "pdf", "html"].includes(action);
    const grammar = Promise.withResolvers(),
      diagram = Promise.withResolvers();
    const started = Promise.withResolvers(),
      drawing = Promise.withResolvers();
    const languages = [];
    await page.route("**/*", async (route) => {
      const url = new URL(route.request().url());
      if (url.origin !== origin) return route.abort();
      if (url.pathname === "/progressive")
        return route.fulfill({
          contentType: "text/html",
          body: '<div id="doc"></div>',
        });
      if (url.pathname.includes("@shikijs_langs_")) {
        languages.push(url.pathname);
        started.resolve();
        await grammar.promise;
      }
      if (url.pathname.endsWith("/mermaid.js")) {
        drawing.resolve();
        await diagram.promise;
      }
      return route.continue();
    });
    await page.goto(origin + "/progressive");
    await page.evaluate(async () => {
      window.events = [];
      window.webkit = {
        messageHandlers: {
          devbar: {
            postMessage: async (raw) => {
              const { type, payload } = JSON.parse(raw);
              window.events.push({ type, payload });
              return "{}";
            },
          },
        },
      };
      const { PageShell } = await import("/src/editor/page-shell.ts");
      const { DocPage } = await import("/src/doc/page.ts");
      const doc = (window.doc = new DocPage(
        new PageShell(document.querySelector("#doc"), "doc"),
      ));
      doc.setPreviewPending(true, 1);
      doc.import(
        "# First\n\n```swift\nlet n = 1\n```\n\n```mermaid\nflowchart TD\n A-->B\n```",
        "one.md",
        "markdown",
        "first",
        undefined,
        "preview",
        true,
        1,
      );
    });
    await page.waitForFunction(() =>
      window.events.some((e) => e.type === "doc.loaded"),
    );
    await started.promise;
    await page.evaluate(() => {
      window.original = window.doc.pending;
    });
    assert.equal(await page.locator("h1").innerText(), "First");
    assert.ok(await page.locator("pre.plain").isVisible());
    assert.equal(await page.locator(".mmd[data-src]").count(), 1);
    assert.equal(await page.locator(".mmd svg").count(), 0);
    assert.equal(languages.length, 1);
    assert.match(languages[0], /swift/);
    if (exporting)
      await page.evaluate((format) => {
        window.exporting = window.doc.export(format);
      }, action);
    if (action === "replace")
      await page.evaluate(() =>
        window.doc.import(
          "# Second",
          "two.md",
          "markdown",
          "second",
          undefined,
          "preview",
          true,
          2,
        ),
      );
    grammar.resolve();
    if (action !== "replace") {
      await drawing.promise;
      assert.ok(await page.locator("pre.shiki").isVisible());
      assert.equal(
        await page.evaluate(() =>
          window.events.some((e) =>
            ["preview.export", "doc.hydrated"].includes(e.type),
          ),
        ),
        false,
      );
      if (action === "release")
        await page.evaluate(() => window.doc.releaseMemory());
    }
    diagram.resolve();
    if (exporting) {
      await page.evaluate(() => window.exporting);
      const html = await page.evaluate(
        () =>
          window.events.find((e) => e.type === "preview.export").payload.html,
      );
      assert.match(html, /class="shiki/);
      assert.match(html, /<svg/);
      await page.waitForFunction(() =>
        window.events.some((e) => e.type === "doc.hydrated"),
      );
    } else {
      await page.evaluate(() => window.original);
      assert.equal(
        await page
          .locator(".preview")
          .textContent()
          .then((s) => s.trim()),
        action === "replace" ? "Second" : "",
      );
      assert.equal(
        await page.evaluate(() =>
          window.events.some(
            (e) => e.type === "doc.hydrated" && e.payload.loadID === 1,
          ),
        ),
        false,
      );
    }
    console.log(action, "passed");
    await page.close();
  }
} finally {
  await browser.close();
}
