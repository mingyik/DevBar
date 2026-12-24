import { expect, it } from "vitest";
import {
  extractSequenceData,
  styleNativeSequence,
  renderSequenceDiagram,
  type SequenceData,
} from "../src/doc/sequence";

const colors = {
  actorBkg: "#101010",
  actorBorder: "#606060",
  actorTextColor: "#f0f0f0",
  actorLineColor: "#808080",
  signalColor: "#d0d0d0",
  signalTextColor: "#e0e0e0",
  labelBoxBkgColor: "#202020",
  labelBoxBorderColor: "#707070",
  labelTextColor: "#ffffff",
  loopTextColor: "#cccccc",
  noteBkgColor: "#303030",
  noteBorderColor: "#808080",
  noteTextColor: "#f5f5f5",
  lineColor: "#808080",
  textColor: "#eeeeee",
  fontSize: "16px",
  fontFamily: "-apple-system, BlinkMacSystemFont, sans-serif",
};
const measure = (text: string) =>
  Array.from(text).reduce(
    (width, char) => width + (char.charCodeAt(0) > 0x2e7f ? 16 : 8),
    0,
  );
function sampleData(): SequenceData {
  return {
    actors: [
      {
        id: "A",
        label: "社区 Video",
        type: "participant",
        links: {},
        properties: {},
      },
      {
        id: "B",
        label: "候选预加载",
        type: "participant",
        links: {},
        properties: {},
      },
      {
        id: "C",
        label: "磁盘视频池",
        type: "participant",
        links: {},
        properties: {},
      },
    ],
    messages: [
      {
        type: 2,
        from: "A",
        to: "A",
        placement: 2,
        message: "Feed 首屏或预翻页回包已到<br/>当前视频也已出首帧",
      },
      { type: 0, from: "A", to: "B", message: "从回包尾部倒序挑未展示的视频" },
      { type: 10, message: "逐条处理候选" },
      { type: 0, from: "B", to: "B", message: "按起播档位预载 1 MB" },
      { type: 0, from: "B", to: "B", message: "有有效封面 URL 时，等封面写盘" },
      { type: 12, message: "媒体完成且候选仍有效" },
      { type: 0, from: "B", to: "B", message: "计入本轮已完成候选" },
      { type: 14 },
      { type: 12, message: "本轮凑满 3 条" },
      { type: 0, from: "B", to: "C", message: "原子换成这 3 条" },
      { type: 13, message: "本轮不足 3 条" },
      { type: 0, from: "B", to: "C", message: "有空位才补入" },
      { type: 14 },
      { type: 15, message: "预载失败或候选失效" },
      { type: 0, from: "B", to: "B", message: "跳过这条，处理下一条" },
      { type: 16 },
      { type: 11 },
      { type: 15, message: "用户滑到池里的视频并实际展示" },
      { type: 0, from: "A", to: "B", message: "标记此 contentId 已展示" },
      { type: 0, from: "B", to: "C", message: "移除此视频记录" },
      { type: 0, from: "B", to: "B", message: "有待预载候选就继续准备" },
      {
        type: 2,
        from: "A",
        to: "A",
        placement: 2,
        message: "后续预翻页回包可继续补选<br/>预载成功后按上面的规则补池",
      },
      { type: 16 },
    ],
    boxCount: 0,
    title: "",
    sequenceNumbers: false,
    created: 0,
    destroyed: 0,
  };
}
function render(data = sampleData()) {
  return renderSequenceDiagram(data, {
    themeVariables: colors,
    fontFamily: colors.fontFamily,
    fontSize: 16,
    measureText: measure,
  })!;
}
function size(svg: string) {
  const match = /viewBox="0 0 (\d+) (\d+)"/.exec(svg);
  return { width: Number(match?.[1]), height: Number(match?.[2]) };
}
function count(svg: string, pattern: RegExp) {
  return (svg.match(pattern) ?? []).length;
}

it("renders the Winc sample with compact frames, dashed lifelines and right-angle self calls", () => {
  const svg = render();
  expect(svg).toContain('aria-roledescription="sequence"');
  expect(svg).not.toContain("mmd-error");
  expect(count(svg, /class="actor-line"/g)).toBe(3);
  expect(count(svg, /class="loopLine"/g)).toBe(6);
  expect(count(svg, /class="actor actor-/g)).toBe(6);
  expect(count(svg, /class="note"/g)).toBe(2);
  expect(
    count(svg, /class="labelText"[^>]*>(?:loop|alt|opt)</g),
  ).toBeGreaterThan(3);
  expect(count(svg, /class="messageLine"[^>]*d="[^"]*L[^"]*L[^"]*L/g)).toBe(5);
  expect(svg).toContain('stroke-dasharray="3 4"');
  expect(svg).toContain("[逐条处理候选]");
  expect(svg).toContain("[本轮不足 3 条]");
  expect(svg).toContain("Feed 首屏或预翻页回包已到");
  expect(svg).toContain("当前视频也已出首帧");
});
it("sizes actor columns from measured text", () => {
  const short = render();
  const longer = sampleData();
  longer.actors[0].label = "一个明显更长的参与者名称";
  longer.messages[1].message = "这条消息文字也需要占据更宽的列间距";
  const wide = render(longer);
  expect(size(wide).width).toBeGreaterThan(size(short).width);
});
it("wraps long notes without relying on literal line breaks", () => {
  const data = sampleData();
  data.messages = [
    {
      type: 2,
      from: "A",
      to: "A",
      placement: 2,
      message: "很长的注释文字".repeat(16),
    },
  ];
  const svg = render(data);
  expect(count(svg, /class="noteText"/g)).toBeGreaterThan(2);
  expect(svg).toContain("很长的注释文字");
  expect(svg).not.toContain("<br");
});
it("escapes diagram text and uses palette values from theme variables", () => {
  const data = sampleData();
  data.messages = [
    { type: 1, from: "A", to: "B", message: '<script>"x" & y</script>' },
  ];
  const svg = render(data);
  expect(svg).toContain("&lt;script&gt;&quot;x&quot; &amp; y&lt;/script&gt;");
  expect(svg).not.toContain("<script>");
  expect(svg).toContain(`stroke="${colors.signalColor}"`);
  expect(svg).toContain(`fill="${colors.actorBkg}"`);
  expect(svg).toContain('stroke-dasharray="4 4"');
});
it("adapts note tone, compact padding and text contrast between themes", () => {
  const variables = {
    ...colors,
    noteBkgColor: "light-yellow",
    noteBorderColor: "light-border",
    noteTextColor: "light-text",
    textColor: "dark-text",
    cScaleInv10: "dark-warm",
    cScalePeer7: "dark-gold",
  };
  const light = renderSequenceDiagram(sampleData(), {
    theme: "light",
    themeVariables: variables,
    measureText: measure,
  })!;
  expect(light).toContain('fill="light-yellow" fill-opacity="0.42"');
  expect(light).toContain('stroke="light-border" stroke-opacity="0.7"');
  expect(light).toContain('fill="light-text"');
  expect(light).toContain('class="note"');
  expect(light).toMatch(/class="note"[^>]*height="48"/);
  const dark = renderSequenceDiagram(sampleData(), {
    theme: "dark",
    themeVariables: variables,
    measureText: measure,
  })!;
  expect(dark).toContain('fill="dark-warm" fill-opacity="0.17"');
  expect(dark).toContain('stroke="dark-gold" stroke-opacity="0.76"');
  expect(dark).toContain('fill="dark-text"');
  expect(dark).toContain('stroke-dasharray="3 4" stroke-opacity="0.46"');
});
it("returns null for unsupported message syntax", () => {
  const data = sampleData();
  data.messages = [{ type: 19, from: "A", to: "B", message: "parallel" }];
  expect(
    renderSequenceDiagram(data, {
      themeVariables: colors,
      measureText: measure,
    }),
  ).toBeNull();
});
it("extracts supported parser data and falls back to null for complex diagrams", () => {
  const actors = () =>
    new Map([
      [
        "A",
        {
          name: "A",
          description: "甲",
          type: "participant",
          links: {},
          properties: {},
        },
      ],
      [
        "B",
        {
          name: "B",
          description: "乙",
          type: "actor",
          links: {},
          properties: {},
        },
      ],
    ]);
  const base = {
    getActors: actors,
    getMessages: () => [
      { type: 0, from: "A", to: "B", message: "hello", activate: false },
    ],
    getBoxes: () => [],
    getDiagramTitle: () => "",
    showSequenceNumbers: () => false,
    getCreatedActors: () => new Map(),
    getDestroyedActors: () => new Map(),
  };
  expect(extractSequenceData(base)?.actors.map((actor) => actor.label)).toEqual(
    ["甲", "乙"],
  );
  expect(
    extractSequenceData({ ...base, getBoxes: () => [{ name: "Group" }] }),
  ).toBeNull();
  expect(
    extractSequenceData({
      ...base,
      getMessages: () => [{ type: 17, message: "activation" }],
    }),
  ).toBeNull();
  expect(
    extractSequenceData({
      ...base,
      getActors: () =>
        new Map([
          [
            "A",
            {
              name: "A",
              description: "A",
              type: "database",
              links: {},
              properties: {},
            },
          ],
        ]),
    }),
  ).toBeNull();
  expect(
    extractSequenceData({ ...base, getDiagramTitle: () => "Title" }),
  ).toBeNull();
  expect(
    extractSequenceData({ ...base, showSequenceNumbers: () => true }),
  ).toBeNull();
  expect(
    extractSequenceData({
      ...base,
      getCreatedActors: () => new Map([["C", 0]]),
    }),
  ).toBeNull();
});
it("centers multiline notes and interrupts only covered lifelines", () => {
  const data = sampleData();
  data.messages = [data.messages[0]];
  const svg = render(data);
  const [, x, y, w, h] =
    /class="note" x="([^"]+)" y="([^"]+)" width="([^"]+)" height="([^"]+)"/.exec(
      svg,
    )!;
  const center = Number(x) + Number(w) / 2;
  expect(count(svg, /class="noteText"[^>]+text-anchor="middle"/g)).toBe(2);
  expect(svg.split(`class="noteText" x="${center}"`)).toHaveLength(3);
  expect(svg).toContain(
    `L ${center} ${y} M ${center} ${Number(y) + Number(h)}`,
  );
  expect(count(svg, /class="actor-line" d="M [^"]+ M /g)).toBe(1);
});
it("keeps side notes between adjacent lifelines even with wide actor boxes", () => {
  const data = sampleData();
  data.messages = [0, 1].map((placement) => ({
    type: 2,
    from: "B",
    to: "B",
    placement,
    message: "较长的侧边注释需要避让相邻的生命线",
  }));
  const svg = render(data);
  const [a, b, c] = Array.from(
    svg.matchAll(/class="actor-line" d="M ([^ ]+)/g),
    (m) => Number(m[1]),
  );
  const [left, right] = Array.from(
    svg.matchAll(/class="note" x="([^"]+)"[^>]+width="([^"]+)"/g),
    (m) => [Number(m[1]), Number(m[1]) + Number(m[2])],
  );
  expect(left[0]).toBeGreaterThan(a);
  expect(left[1]).toBeLessThan(b);
  expect(right[0]).toBeGreaterThan(b);
  expect(right[1]).toBeLessThan(c);
});
it("keeps parallel branches compact and breaks intermediate lifelines behind labels", () => {
  const data = sampleData();
  data.messages = [
    { type: 19, message: "并行准备" },
    {
      type: 0,
      from: "A",
      to: "C",
      message: "Preflight requestConsentInfoUpdate",
    },
    { type: 20, message: "后台准备" },
    { type: 0, from: "A", to: "A", message: "等待 Active" },
    { type: 21 },
  ];
  const svg = render(data);
  expect(svg).toContain(">par</text>");
  expect(svg).toContain("[后台准备]");
  expect(svg).toMatch(/class="actor-line" d="M [^"]+ M /);
  data.messages[2].type = 13;
  expect(render(data)).toBeNull();
});
it("applies the same warm note palette to native sequence fallback", () => {
  function styled() {
    return {
      style: {
        fillOpacity: "",
        strokeOpacity: "",
        setProperty(key: string, value: string) {
          Object.assign(this, { [key]: value });
        },
      },
    };
  }
  const rect = styled(),
    label = styled();
  const root = {
    querySelectorAll(selector: string) {
      if (selector === "rect.note") return [rect];
      if (selector.includes(".noteText")) return [label];
      return [];
    },
  };
  styleNativeSequence(root as unknown as SVGSVGElement, "dark", {
    ...colors,
    cScaleInv10: "warm",
    cScalePeer7: "gold",
  });
  expect(rect.style).toMatchObject({
    fill: "warm",
    stroke: "gold",
    fillOpacity: "0.17",
  });
  expect(label.style).toMatchObject({ fill: colors.textColor });
});
it("aligns nested parallel and alternative frames spanning the same lanes", () => {
  const data = sampleData();
  data.messages = [
    { type: 19, message: "并行准备" },
    { type: 12, message: "当前候选有效" },
    { type: 0, from: "A", to: "B", message: "准备" },
    { type: 14 },
    { type: 21 },
  ];
  const frames = Array.from(
    render(data).matchAll(
      /<rect class="loopLine" x="([^"]+)"[^>]*width="([^"]+)"/g,
    ),
    (m) => m.slice(1),
  );
  expect(frames).toHaveLength(2);
  expect(frames[0]).toEqual(frames[1]);
});

it("only restyles unreadable native rect partitions, leaving actor and activation fills alone", () => {
  const rect = {
    getAttribute: (k: string) => (k === "fill" ? "rgb(235,245,255)" : null),
    style: {
      getPropertyValue: () => "",
      setProperty(k: string, v: string) {
        Object.assign(this, { [k]: v });
      },
    },
  };
  const queried: string[] = [];
  const root = {
    querySelectorAll(selector: string) {
      queried.push(selector);
      return selector === "rect.rect" ? [rect] : [];
    },
  } as unknown as SVGSVGElement;
  styleNativeSequence(root, "light", { ...colors, signalTextColor: "#333" });
  expect(rect.style).not.toHaveProperty("fill");
  styleNativeSequence(root, "dark", colors);
  expect(rect.style).toMatchObject({
    strokeWidth: "1",
    fill: expect.any(String),
    stroke: expect.any(String),
  });
  expect(queried).not.toContain("rect");
  expect(queried).not.toContain("rect.actor");
});

it("keeps nested frame edges solid and only dashes interior horizontal separators", () => {
  function frame(top: number, bottom: number) {
    const parentElement = {};
    return [
      [top, top],
      [top, bottom],
      [bottom, bottom],
      [(top + bottom) / 2, (top + bottom) / 2],
    ].map(([y1, y2]) => ({
      parentElement,
      style: {} as CSSStyleDeclaration,
      getAttribute: (key: string) => String(key === "y1" ? y1 : y2),
    }));
  }
  const lines = [...frame(0, 100), ...frame(20, 40)];
  const root = {
    querySelectorAll: (key: string) => (key === "line.loopLine" ? lines : []),
  };
  styleNativeSequence(root as unknown as SVGSVGElement, "dark", colors);
  expect(lines.map((l) => l.style.strokeDasharray)).toEqual([
    "none",
    "none",
    "none",
    "4 4",
    "none",
    "none",
    "none",
    "4 4",
  ]);
  expect(lines.every((l) => l.style.strokeWidth === "1")).toBe(true);
});

it.each(["light", "dark"] as const)(
  "matches native and compact %s line and actor weights",
  (theme) => {
    const line = { style: {} },
      actor = { style: {} },
      arrow = { style: {} };
    const root = {
      querySelectorAll(key: string) {
        if (key === ".actor-line") return [line];
        if (key === "text.actor") return [actor];
        if (key.includes(".messageLine0")) return [arrow];
        return [];
      },
    };
    styleNativeSequence(root as unknown as SVGSVGElement, theme, colors);
    const opacity = theme === "dark" ? "0.46" : "0.5";
    expect(line.style).toMatchObject({
      strokeWidth: "1.1",
      strokeOpacity: opacity,
      strokeDasharray: "3 4",
    });
    expect(arrow.style).toMatchObject({ strokeWidth: "1.35" });
    expect(actor.style).toMatchObject({ fontWeight: "500" });
    const svg = renderSequenceDiagram(sampleData(), {
      theme,
      themeVariables: colors,
      fontFamily: colors.fontFamily,
      fontSize: 16,
      measureText: measure,
    });
    expect(svg).toContain(
      `stroke-width="1.1" stroke-dasharray="3 4" stroke-opacity="${opacity}"`,
    );
    expect(svg).toContain('stroke-width="1.35"');
    expect(svg).toMatch(/class="actorText"[^>]+font-weight="500"/);
    expect(svg).not.toMatch(/class="messageText"[^>]+font-weight/);
  },
);
