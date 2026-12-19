// Keep Mermaid's theme, text runs and markers. Only handle horizontal
// timelines without section headings, whose wrappers map directly to columns.
function readBox(group: Element) {
  const path = group.querySelector(".node-bkg");
  const rule = group.querySelector(".timeline-node line");
  const text = group.querySelector<SVGTextElement>(".timeline-node text");
  const label = text?.parentElement;
  if (!path || !rule || !text || !label || !text.getBBox) return;
  const bounds = text.getBBox();
  if (!bounds.width || !bounds.height) return;
  return { group, path, rule, label, bounds };
}
type Box = NonNullable<ReturnType<typeof readBox>>;
type Column = { boxes: Box[]; connector?: Element };

export function timelineGrid(
  rows: number[],
  columns: number,
  minWidth: number,
  available: number,
  titleWidth: number,
) {
  const cell = Math.max(
    minWidth,
    Math.min(120, Math.floor((available - 40 + 12) / columns) - 12),
  );
  const span = columns * (cell + 12) - 12;
  const width = Math.max(span + 40, titleWidth + 12);
  const x = (width - span) / 2;
  const y = [titleWidth ? 38 : 4];
  for (let i = 1; i < rows.length; i++)
    y.push(y[i - 1] + rows[i - 1] + (i === 1 ? 36 : 10));
  const axis = y[0] + rows[0] + 18;
  const height =
    rows.length === 1
      ? axis + 12
      : y[rows.length - 1] + rows[rows.length - 1] + 20;
  return { cell, width, height, x, y, axis };
}

function line(el: Element, x1: number, y1: number, x2: number, y2: number) {
  for (const [key, value] of Object.entries({ x1, y1, x2, y2 }))
    el.setAttribute(key, String(value));
}

export function timelineLayout(svg: SVGSVGElement) {
  const columns: Column[] = [];
  let axis: Element | undefined;
  const rows: number[] = [];
  let minWidth = 88;
  if (
    svg.querySelectorAll(".timeline-node").length !==
    svg.querySelectorAll(".taskWrapper,.eventWrapper").length
  )
    return;
  for (const group of Array.from(svg.children)) {
    if (group.matches(".taskWrapper")) columns.push({ boxes: [] });
    const column = columns.at(-1);
    if (group.matches(".taskWrapper,.eventWrapper")) {
      const box = readBox(group);
      if (!box || !column) return;
      const row = column.boxes.length;
      rows[row] = Math.max(rows[row] ?? 34, Math.ceil(box.bounds.height) + 14);
      minWidth = Math.max(minWidth, Math.ceil(box.bounds.width) + 26);
      column.boxes.push(box);
    } else if (group.matches(".lineWrapper")) {
      const edge = group.querySelector("line");
      if (!edge) return;
      if (edge.getAttribute("y1") === edge.getAttribute("y2")) {
        if (axis) return;
        axis = edge;
      } else if (
        column &&
        !column.connector &&
        edge.getAttribute("x1") === edge.getAttribute("x2")
      )
        column.connector = edge;
      else return;
    }
  }
  if (!axis || !columns.length) return;
  const title = svg.querySelector<SVGTextElement>(":scope > text");
  let titleWidth = 0;
  if (title) {
    title.setAttribute("font-size", "20");
    title.setAttribute("text-anchor", "middle");
    title.setAttribute("y", "0");
    const b = title.getBBox();
    titleWidth = Math.ceil(b.width);
    title.setAttribute("y", String(16 - b.y - b.height / 2));
  }
  let last = 0;
  return (available: number) => {
    const {
      cell,
      width,
      height,
      x,
      y,
      axis: axisY,
    } = timelineGrid(rows, columns.length, minWidth, available, titleWidth);
    if (last === cell) return width;
    last = cell;
    title?.setAttribute("x", String(width / 2));
    line(axis, 6, axisY, width - 10, axisY);
    columns.forEach(({ boxes, connector }, i) => {
      const left = x + i * (cell + 12),
        cx = left + cell / 2;
      boxes.forEach(({ group, path, rule, label, bounds: b }, j) => {
        const h = rows[j];
        group.setAttribute("transform", `translate(${left},${y[j]})`);
        path.setAttribute(
          "d",
          `M0 ${h}V5Q0 0 5 0H${cell - 5}Q${cell} 0 ${cell} 5V${h}Z`,
        );
        line(rule, 0, h, cell, h);
        label.setAttribute(
          "transform",
          `translate(${(cell - b.width) / 2 - b.x},${(h - b.height) / 2 - b.y})`,
        );
      });
      const end = boxes.length - 1;
      if (connector)
        line(connector, cx, y[0] + rows[0], cx, y[end] + rows[end] + 14);
    });
    svg.setAttribute("width", String(width));
    svg.setAttribute("height", String(height));
    svg.setAttribute("viewBox", `0 0 ${width} ${height}`);
    return width;
  };
}
