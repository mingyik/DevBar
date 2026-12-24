/* global document, getComputedStyle, Image */
import assert from "node:assert/strict";
import process from "node:process";
const { chromium } = await import(
  process.env.DEVBAR_PLAYWRIGHT_MODULE ?? "playwright"
);
const browser = await chromium.launch({ channel: "chromium", headless: true });
try {
  const page = await browser.newPage({
    viewport: { width: 1450, height: 1000 },
  });
  await page.route("**/*", (route) =>
    route.request().url().startsWith("http://127.0.0.1:5173/")
      ? route.continue()
      : route.abort(),
  );
  await page.route("**/contrast-test", (route) =>
    route.fulfill({
      contentType: "text/html",
      body: '<!doctype html><article class="prose"></article>',
    }),
  );
  await page.goto("http://127.0.0.1:5173/contrast-test");
  const failures = await page.evaluate(
    async (samples) => {
      const { renderMermaidElements } = await import("/src/doc/mermaid.ts");
      const { contrast, parseColor } =
        await import("/src/doc/diagram-contrast.ts");
      for (const sheet of [
        "theme/tokens",
        "styles/prose",
        "styles/code",
        "styles/mermaid",
        "styles/table",
      ])
        await import("/src/" + sheet + ".css");
      const failures = [];
      const root = document.querySelector("article");
      const canvas = document.createElement("canvas");
      const ctx = canvas.getContext("2d", { willReadFrequently: true });
      const pixel = (x, y) => {
        const [r, g, b] = ctx.getImageData(x, y, 1, 1).data;
        return { r, g, b, a: 1 };
      };
      for (const theme of ["dark", "light"]) {
        document.documentElement.dataset.theme = theme;
        const base = getComputedStyle(document.documentElement)
          .getPropertyValue("--snapshot-background")
          .trim();
        const check = (name, ink, paper, minimum = 4.5) => {
          const ratio = contrast(ink, paper);
          if (!(ratio >= minimum)) failures.push([theme, name, ratio]);
        };
        root.innerHTML =
          "<h2>Heading</h2><p><strong>Strong</strong><a>Link</a><code>Inline</code></p><blockquote>Quote</blockquote>";
        for (const el of root.querySelectorAll("h2,strong,a,code,blockquote")) {
          const css = getComputedStyle(el);
          for (const paint of [base, css.backgroundColor]) {
            ctx.fillStyle = paint;
            ctx.fillRect(0, 0, 1, 1);
          }
          const paper = pixel(0, 0);
          ctx.fillStyle = css.color;
          ctx.fillRect(0, 0, 1, 1);
          check(el.tagName, pixel(0, 0), paper);
        }
        for (const [name, source] of Object.entries(samples)) {
          root.innerHTML = '<div class="mmd"></div>';
          root.firstChild.dataset.src =
            theme === "light"
              ? source
                  .replaceAll("235,245,255", "30,40,60")
                  .replaceAll("#eef6ff", "#1e283c")
                  .replaceAll("#fff3e0", "#302820")
              : source;
          await renderMermaidElements(root, theme);
          const svg = root.querySelector("svg");
          if (!svg) throw Error(name);
          const box = svg.getBoundingClientRect();
          // Rasterize just the backing shapes, including nested translucent notes.
          const copy = svg.cloneNode(true);
          copy.querySelectorAll("text").forEach((text) => text.remove());
          const image = new Image();
          image.src =
            "data:image/svg+xml;charset=utf-8," +
            encodeURIComponent(copy.outerHTML);
          await image.decode();
          canvas.width = Math.ceil(box.width);
          canvas.height = Math.ceil(box.height);
          ctx.fillStyle = base;
          ctx.fillRect(0, 0, canvas.width, canvas.height);
          ctx.drawImage(image, 0, 0, box.width, box.height);
          for (const text of svg.querySelectorAll("text")) {
            const bounds = text.getBoundingClientRect();
            if (!text.textContent.trim() || !bounds.width) continue;
            const label = text.querySelector("tspan:not(:has(tspan))") ?? text;
            const ink = parseColor(getComputedStyle(label).fill);
            const css = getComputedStyle(text);
            if (css.paintOrder.startsWith("stroke") && css.stroke !== "none") {
              check(name, ink, parseColor(css.stroke));
              continue;
            }
            // Median contrast avoids counting a single grid line as the background.
            const scores = [0.25, 0.4, 0.5, 0.6, 0.75]
              .map((x) =>
                contrast(
                  ink,
                  pixel(
                    bounds.x - box.x + x * bounds.width,
                    bounds.y - box.y + 0.48 * bounds.height,
                  ),
                ),
              )
              .sort((a, b) => a - b);
            if (scores[2] < 4.5)
              failures.push([theme, name, text.textContent, scores[2]]);
          }
          const color = (selector, property) =>
            parseColor(getComputedStyle(svg.querySelector(selector))[property]);
          if (name === "xy")
            check(
              name,
              color(".bar-plot-0 rect", "stroke"),
              color(".main > rect", "fill"),
              3,
            );
          if (name === "quad")
            check(
              name,
              color(".border line", "stroke"),
              color(".quadrant rect", "fill"),
              3,
            );
          if (name === "git")
            check(
              name,
              color(".commit-arrows .arrow1", "stroke"),
              parseColor(base),
              3,
            );
        }
      }
      return failures;
    },
    {
      box: `sequenceDiagram
box rgb(235,245,255) Group
participant A
participant B
end
participant C
A->>B: Hello
Note over A,B: Memo
rect rgb(235,245,255)
B->>C: Outer
Note right of B: Nested
end`,
      branches: `sequenceDiagram
critical Check
A->>B: test
option Failed
B-->>A: reply
end
break Stop
A->>B: done
end
par One
A->>B: First
and Two
B->>A: Second
end
loop Repeat
alt Yes
A->>B: pass
else No
opt Opt
B->>A: retry
end
end
end`,
      flow: `flowchart TD
subgraph G [Group]
A[Alpha] -->|next| B(Beta)
end
B --> C[Gamma]
style A fill:#eef6ff
classDef light fill:#fff3e0
class B light
style G fill:#eef6ff`,
      graph: `graph LR
A[Start] -->|Yes| B{Choice} --> C[Finish]`,
      state: `stateDiagram-v2
[*] --> Idle
state Working {
  Read --> Write: Move
}
Idle --> Working: Start
note right of Idle
  Reminder
end note`,
      class: `classDiagram
class Animal {
 +int age
 +eat()
}
Animal <|-- Duck : inherits
note for Duck "Memo"`,
      er: `erDiagram
CUSTOMER ||--o{ ORDER : places
CUSTOMER {
 string name
 int id PK
 string email
}
ORDER {
 int number
}`,
      gantt: `gantt
dateFormat YYYY-MM-DD
section Tasks
Active :active, a1, 2026-12-20, 6d
Done :done, a2, 2026-12-21, 4d
Critical :crit, a3, 2026-12-22, 6d
Normal :a4, 2026-12-23, 6d`,
      journey: `journey
section Day
Wake up: 5: Me
Work: 3: Me, You
section Evening
Eat: 4: You`,
      git: `gitGraph
commit id: "Initial"
branch develop
checkout develop
commit id: "Work"
checkout main
merge develop`,
      pie: `pie
"Alpha" : 35
"Beta" : 25
"Gamma" : 20
"Delta" : 20`,
      mindmap: `mindmap
  root((Root))
    Alpha
      Child
    Beta`,
      timeline: `timeline
section First
2020 : Launch
2021 : Grow
section Next
2022 : Expand`,
      xy: `xychart-beta
title "Stats"
x-axis [Jan, Feb, Mar]
y-axis "Count" 0 --> 100
bar [30, 60, 70]
line [40, 50, 80]`,
      quad: `quadrantChart
title Quality
x-axis Low --> High
y-axis Small --> Large
quadrant-1 One
quadrant-2 Two
quadrant-3 Three
quadrant-4 Four
Alpha: [0.3, 0.6]
Beta: [0.7, 0.3]`,
      c4: `C4Context
Person(user, "User", "Reader")
System(app, "Application", "System")
Rel(user,app,"Uses")`,
      sankey: `sankey-beta
A,B,10
A,C,20
B,D,10
C,D,20`,
    },
  );
  assert.deepEqual(failures, []);
} finally {
  await browser.close();
}
