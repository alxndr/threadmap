// Packs independent pieces of the graph (connected groups of ideas) into rows
// that fill a canvas of the given aspect ratio, instead of one long line.
// Pure, so it is unit-tested; the hook measures each group and applies offsets.

export interface Box {
  w: number;
  h: number;
}

export interface Offset {
  x: number;
  y: number;
}

/**
 * Shelf packing in the given order: boxes fill a row left to right until the
 * next would pass the row width, then a new row starts below the tallest box
 * so far. The row width is chosen so the packed block's width / height lands
 * near `targetAspect` (canvas width / height). Returns each box's top-left.
 */
export function packBoxes(boxes: Box[], targetAspect: number, gap: number): Offset[] {
  if (boxes.length === 0) return [];

  const area = boxes.reduce((sum, box) => sum + (box.w + gap) * (box.h + gap), 0);
  const widest = Math.max(...boxes.map((box) => box.w));
  const rowWidth = Math.max(widest, Math.sqrt(area * targetAspect));

  const offsets: Offset[] = [];
  let x = 0;
  let y = 0;
  let rowHeight = 0;

  for (const box of boxes) {
    if (x > 0 && x + box.w > rowWidth) {
      x = 0;
      y += rowHeight + gap;
      rowHeight = 0;
    }
    offsets.push({ x, y });
    x += box.w + gap;
    rowHeight = Math.max(rowHeight, box.h);
  }

  return offsets;
}
