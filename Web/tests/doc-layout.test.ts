import { expect, it } from "vitest";
import { chainColumns, visibleTicks } from "../src/doc/diagram-fit";
import { stateGraph, stateLayout } from "../src/doc/state-layout";
import { timelineGrid } from "../src/doc/timeline-layout";

it("keeps the title, timeline and two rows on the same centre", () => {
  for (const width of [260, 320, 710]) {
    const grid = timelineGrid([34, 34], 2, 88, width, 42);
    expect(grid.width).toBeLessThanOrEqual(width);
    expect(grid.height).toBeLessThan(180);
    expect(grid.x + grid.cell + 6).toBe(grid.width / 2);
    expect(grid.axis - grid.y[0] - 34).toBe(grid.y[1] - grid.axis);
  }
});
it("reserves the tallest multiline entry in each row and room for long titles", () => {
  const grid = timelineGrid([50, 70, 34], 2, 140, 270, 440);
  expect(grid.width).toBeGreaterThan(440);
  expect(grid.cell).toBeGreaterThanOrEqual(140);
  expect(grid.y[2] - grid.y[1]).toBe(80);
  expect(grid.height - grid.y[2]).toBe(54);
});
it("folds a long flow into balanced rows", () => {
  expect(chainColumns(8, 90, 600)).toBe(4);
  expect(chainColumns(8, 90, 260)).toBe(2);
  expect(chainColumns(8, 90, 90)).toBe(1);
});
it("keeps endpoints while removing repeated and overlapping dates", () => {
  const ticks = ["a", "a", "b", "c", "d"].map((label, i) => ({
    label,
    x: i * 50,
    w: 40,
  }));
  expect([...visibleTicks(ticks, 1)]).toEqual([0, 2, 3, 4]);
  expect([...visibleTicks(ticks, 0.4)]).toEqual([0, 4]);
});
it("separates parallel and bypass transitions from a self-loop at both widths", () => {
  const graph = stateGraph(`stateDiagram-v2
 [*] --> Ready : 初始化参数
 Ready --> Executing : 开始
 Ready --> Finished : 取消
 Executing --> Executing : 发起请求
 Executing --> Finished : 成功
 Executing --> Finished : 中断
 Finished --> [*] : 完成`)!;
  expect(graph.sides.map((s) => s.side)).toEqual([1, -1]);
  const render = (width: number) =>
    stateLayout(
      graph,
      { ink: "ink", fill: "fill", line: "line", label: "label" },
      "system-ui",
      width,
    );
  const wide = render(600),
    narrow = render(300);
  expect(narrow.width).toBeLessThan(wide.width);
  for (const layout of [wide, narrow]) {
    expect(layout.content.match(/rotate\(/g)).toHaveLength(7);
    expect(layout.content.match(/fill-opacity="0.5"/g)).toHaveLength(7);
  }
});
it.each([
  "state A {\n A --> B\n}",
  "A --> B : <br>",
  "direction LR\nA --> B",
  "A --> B\nA --> C",
])("leaves unsupported states to Mermaid: %s", (source) => {
  expect(stateGraph("stateDiagram-v2\n" + source)).toBeNull();
});

import { compactOptions } from "../src/doc/compact-chart";
it("sizes sparse charts by data density", () => {
  expect(compactOptions("xychart-beta\nbar [1,2,3]").xyChart?.width).toBe(300);
  expect(
    compactOptions("xychart\nline [1,2,3,4,5]").xyChart?.width,
  ).toBeGreaterThan(300);
  expect(compactOptions("sankey-beta\nA,B,3").sankey?.width).toBe(324);
  expect(
    compactOptions("journey\nsection 文稿\n阅读: 5: 用户").journey?.width,
  ).toBe(92);
  expect(
    compactOptions("quadrantChart\nA: [0.2,0.3]").quadrantChart?.chartHeight,
  ).toBe(320);
  expect(compactOptions('C4Context\nPerson(a,"用户")').c4?.width).toBe(124);
});
it.each([
  "---\nconfig: {}\n---\njourney\nA: 5",
  "xychart\nbar [1,2,3,4,5,6,7,8,9]",
  "journey\n一个过长的步骤说明: 5: 用户",
  "sankey\nVeryLongName,B,3",
  "C4Context\nBoundary(a) {",
  "quadrantChart\nquadrant-1 Prioritize",
])("retains native sizing for %s", (source) => {
  expect(compactOptions(source)).toEqual({});
});
