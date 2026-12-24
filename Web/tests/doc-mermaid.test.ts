import { expect, it } from "vitest";
import {
  fittedDiagramWidth,
  styleFlowLabels,
  diagramLayout,
  mermaidOptions,
  pngDimensions,
} from "../src/doc/mermaid";
it.each(["light", "dark"] as const)(
  "%s keeps strict security and the library theme",
  (theme) => {
    const options = mermaidOptions(theme);
    expect(options.securityLevel).toBe("strict");
    expect(options.htmlLabels).toBe(false);
    expect(options.theme).toBe(theme === "dark" ? "dark" : "default");
    for (const key of [
      "secure",
      "securityLevel",
      "startOnLoad",
      "maxTextSize",
      "suppressErrorRendering",
      "maxEdges",
      "theme",
      "themeVariables",
      "themeCSS",
      "look",
      "fontFamily",
      "darkMode",
      "htmlLabels",
    ])
      expect(options.secure).toContain(key);
    expect(options.journey?.textPlacement).toBe("tspan");
    expect(options.themeVariables).toBeUndefined();
  },
);
it("compact spacing is scoped to diagram types with safe layout controls", () => {
  const options = mermaidOptions("dark");
  expect(options.flowchart).toMatchObject({
    htmlLabels: false,
    useMaxWidth: false,
    diagramPadding: 4,
    nodeSpacing: 26,
    rankSpacing: 30,
    subGraphTitleMargin: { top: 2, bottom: 4 },
  });
  expect(options.state).toMatchObject({
    useMaxWidth: false,
    nodeSpacing: 26,
    rankSpacing: 30,
  });
  expect(options.class).toMatchObject({
    useMaxWidth: false,
    diagramPadding: 4,
    nodeSpacing: 26,
    rankSpacing: 30,
  });
  expect(options.er).toMatchObject({
    useMaxWidth: false,
    diagramPadding: 8,
    nodeSpacing: 60,
    rankSpacing: 40,
  });
  expect(options.sequence).toMatchObject({
    diagramMarginX: 30,
    diagramMarginY: 8,
    actorMargin: 24,
    boxMargin: 14,
    boxTextMargin: 5,
    noteMargin: 6,
    messageMargin: 20,
  });
  expect(options.gantt).toMatchObject({ useMaxWidth: false, useWidth: 640 });
  expect(options.flowchart?.minNodeWidth).toBe(0);
  expect(options.journey).toEqual({ textPlacement: "tspan" });
});
it("layout is selected by the supported root layout option", () => {
  expect(mermaidOptions("light").layout).toBe("dagre");
  expect(mermaidOptions("dark").layout).toBe("dagre");
});
it("diagram fitting keeps natural size, shrinks continuously, and floors readability", () => {
  expect(fittedDiagramWidth(300, 800)).toBe(300);
  expect(fittedDiagramWidth(800, 800)).toBe(800);
  expect(fittedDiagramWidth(800, 710)).toBe(710);
  expect(fittedDiagramWidth(800, 704)).toBe(704);
  expect(fittedDiagramWidth(800, 703)).toBe(704);
  expect(fittedDiagramWidth(800, 300)).toBe(704);
  expect(fittedDiagramWidth(800, 0)).toBe(800);
});
it("PNG checks the actual 2x allocation and finite edges", () => {
  expect(pngDimensions(370, 58)).toEqual({ width: 740, height: 116 });
  for (const [w, h] of [
    [5000, 1],
    [2500, 2500],
    [Infinity, 1],
    [0, 2],
  ])
    expect(() => pngDimensions(w, h)).toThrow();
});
it("only known unreadable library parts get a local contrast correction", async () => {
  const { textContrastKind } = await import("../src/doc/mermaid");
  expect(textContrastKind("journey\n title Reading", "light")).toBe("journey");
  expect(textContrastKind("journey\n title Reading", "dark")).toBeNull();
  expect(textContrastKind('C4Context\nPerson(a, "A")', "dark")).toBe("c4");
  expect(
    textContrastKind('C4Context\nPerson(a, "A", $fontColor="red")', "dark"),
  ).toBeNull();
  expect(
    textContrastKind(
      'C4Context\nUpdateElementStyle(a, $bgColor="blue")',
      "dark",
    ),
  ).toBeNull();
  expect(textContrastKind("sankey-beta\n A,B,5", "dark")).toBe("sankey");
  expect(textContrastKind("mindmap\n root((工具))\n  文稿", "dark")).toBe(
    "darkMindmap",
  );
  expect(textContrastKind("mindmap\n root((工具))\n  文稿", "light")).toBe(
    "lightMindmap",
  );
  expect(textContrastKind("mindmap\n root((工具))", "dark")).not.toBe(
    "lightMindmap",
  );
  expect(
    textContrastKind("timeline\n title 开发\n section 第一阶段", "dark"),
  ).toBe("darkTimeline");
  expect(textContrastKind("timeline\n title 开发", "light")).toBeNull();
  expect(
    textContrastKind(
      "mindmap\n root((工具))\n  文稿:::custom\nclassDef custom fill:#fff",
      "dark",
    ),
  ).toBeNull();
  expect(
    textContrastKind(
      '%%{init: { themeVariables: { primaryColor: "red" } }}%%\nmindmap\n root((工具))',
      "dark",
    ),
  ).toBeNull();
  expect(
    textContrastKind(
      "timeline\n title 开发\n section 第一阶段\n style X fill:#fff",
      "dark",
    ),
  ).toBeNull();
  expect(textContrastKind("flowchart LR\n A --> B", "dark")).toBeNull();
});
it("spends side padding before shrinking diagram text", () => {
  expect(diagramLayout(600, 620, 16)).toEqual({ display: 600, gutter: 0 });
  expect(diagramLayout(600, 608, 16)).toEqual({ display: 600, gutter: 4 });
  expect(diagramLayout(600, 600, 16)).toEqual({ display: 600, gutter: 8 });
  expect(diagramLayout(600, 590, 16)).toEqual({ display: 590, gutter: 8 });
  expect(diagramLayout(600, 320, 16)).toEqual({ display: 528, gutter: 8 });
});

it.each(["light", "dark"] as const)(
  "pads only %s flowchart edge labels",
  (theme) => {
    const attrs: Record<string, string> = {
      x: "-10",
      y: "-1",
      width: "20",
      height: "22",
    };
    const rect = {
      getAttribute: (key: string) => attrs[key],
      setAttribute: (key: string, value: string) => {
        attrs[key] = value;
      },
      style: {
        setProperty: (key: string, value: string) => {
          attrs[key] = value;
        },
      },
    };
    const root = {
      querySelectorAll: (selector: string) =>
        selector === ".edgeLabel rect.background" ? [rect] : [],
    };
    styleFlowLabels(root as unknown as SVGSVGElement, theme);
    expect(attrs).toMatchObject({
      x: "-13",
      y: "-2",
      width: "26",
      height: "24",
      rx: "3",
      opacity: theme === "dark" ? "0.84" : "0.9",
    });
  },
);
