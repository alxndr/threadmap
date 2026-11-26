import { describe, expect, it } from "vitest";
import { packBoxes, type Box } from "./pack";

const overlaps = (a: Box & { x: number; y: number }, b: Box & { x: number; y: number }) =>
  a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;

function placed(boxes: Box[], aspect: number, gap = 10) {
  return packBoxes(boxes, aspect, gap).map((offset, i) => ({ ...boxes[i], ...offset }));
}

describe("packBoxes", () => {
  it("wraps many equal boxes into rows near the target aspect ratio, not one line", () => {
    const boxes = Array.from({ length: 24 }, () => ({ w: 64, h: 64 }));
    const result = placed(boxes, 16 / 9);
    const width = Math.max(...result.map((b) => b.x + b.w));
    const height = Math.max(...result.map((b) => b.y + b.h));
    const rows = new Set(result.map((b) => b.y)).size;

    expect(rows).toBeGreaterThan(1);
    expect(width / height).toBeGreaterThan(1);
    expect(width / height).toBeLessThan(3.5);
  });

  it("never overlaps boxes of mixed sizes", () => {
    const boxes = [{ w: 300, h: 200 }, { w: 64, h: 64 }, { w: 150, h: 300 }, { w: 64, h: 64 }, { w: 220, h: 90 }];
    const result = placed(boxes, 1.5);
    for (let i = 0; i < result.length; i++) {
      for (let j = i + 1; j < result.length; j++) expect(overlaps(result[i], result[j])).toBe(false);
    }
  });

  it("keeps the given order: earlier boxes come first in reading order", () => {
    const result = placed(Array.from({ length: 6 }, () => ({ w: 50, h: 50 })), 1);
    const readingOrder = [...result.keys()].sort((a, b) => result[a].y - result[b].y || result[a].x - result[b].x);
    expect(readingOrder).toEqual([0, 1, 2, 3, 4, 5]);
  });

  it("places a single box at the origin, and handles none", () => {
    expect(packBoxes([{ w: 500, h: 40 }], 2, 10)).toEqual([{ x: 0, y: 0 }]);
    expect(packBoxes([], 2, 10)).toEqual([]);
  });
});
