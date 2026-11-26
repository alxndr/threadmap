import { describe, expect, it } from "vitest";
import { packAround, stretchToAspect, type Point } from "./fill";

const bounds = (points: Point[]) => {
  const xs = points.map((p) => p.x);
  const ys = points.map((p) => p.y);
  return { w: Math.max(...xs) - Math.min(...xs), h: Math.max(...ys) - Math.min(...ys) };
};

describe("stretchToAspect", () => {
  it("spreads a wide layout vertically until it matches the canvas shape", () => {
    const wide = [{ x: 0, y: 0 }, { x: 400, y: 150 }, { x: 800, y: 300 }]; // 8:3, needs 1.5x
    const result = bounds(stretchToAspect(wide, 16 / 9));
    expect(result.w / result.h).toBeCloseTo(16 / 9, 5);
    expect(result.w).toBe(800); // only the short direction grows
  });

  it("spreads a tall layout horizontally", () => {
    const tall = [{ x: 0, y: 0 }, { x: 150, y: 300 }, { x: 300, y: 600 }]; // 1:2, needs 2x for 1:1
    const result = bounds(stretchToAspect(tall, 1));
    expect(result.w / result.h).toBeCloseTo(1, 5);
    expect(result.h).toBe(600);
  });

  it("only ever expands spacing, so circles that did not overlap still do not", () => {
    const points = [{ x: 0, y: 0 }, { x: 100, y: 10 }, { x: 30, y: 40 }];
    const result = stretchToAspect(points, 3);
    for (let i = 0; i < points.length; i++) {
      for (let j = i + 1; j < points.length; j++) {
        const before = Math.hypot(points[i].x - points[j].x, points[i].y - points[j].y);
        const after = Math.hypot(result[i].x - result[j].x, result[i].y - result[j].y);
        expect(after).toBeGreaterThanOrEqual(before - 1e-9);
      }
    }
  });

  it("caps how far it stretches, so a line of ideas does not become a cloud", () => {
    const line = [{ x: 0, y: 0 }, { x: 1000, y: 1 }];
    const result = bounds(stretchToAspect(line, 1));
    expect(result.h).toBeLessThanOrEqual(1 * 3 + 1e-9);
  });

  it("leaves a single point or a degenerate layout alone", () => {
    expect(stretchToAspect([{ x: 5, y: 5 }], 2)).toEqual([{ x: 5, y: 5 }]);
    expect(stretchToAspect([{ x: 0, y: 0 }, { x: 10, y: 0 }], 2)).toEqual([{ x: 0, y: 0 }, { x: 10, y: 0 }]);
    expect(stretchToAspect([], 2)).toEqual([]);
  });
});


describe("packAround", () => {
  type Placed = { x: number; y: number; w: number; h: number };
  const placedBoxes = (boxes: { w: number; h: number }[], aspect: number, gap: number): Placed[] =>
    packAround(boxes, aspect, gap).map((center, i) => ({
      x: center.x - boxes[i].w / 2,
      y: center.y - boxes[i].h / 2,
      w: boxes[i].w,
      h: boxes[i].h,
    }));
  const overlap = (a: Placed, b: Placed, gap: number) =>
    a.x < b.x + b.w + gap - 1e-9 && b.x < a.x + a.w + gap - 1e-9 && a.y < b.y + b.h + gap - 1e-9 && b.y < a.y + a.h + gap - 1e-9;

  it("puts the first (largest) group at the centre", () => {
    expect(packAround([{ w: 300, h: 200 }], 2, 10)).toEqual([{ x: 0, y: 0 }]);
    expect(packAround([], 2, 10)).toEqual([]);
  });

  it("never overlaps groups, keeping the gap between them", () => {
    const boxes = [{ w: 600, h: 400 }, { w: 200, h: 120 }, { w: 88, h: 88 }, { w: 300, h: 90 }, { w: 88, h: 88 }, { w: 150, h: 260 }];
    const result = placedBoxes(boxes, 16 / 9, 20);
    for (let i = 0; i < result.length; i++) {
      for (let j = i + 1; j < result.length; j++) expect(overlap(result[i], result[j], 20)).toBe(false);
    }
  });

  it("fills toward the canvas shape instead of a line", () => {
    const boxes = Array.from({ length: 30 }, () => ({ w: 88, h: 88 }));
    const result = placedBoxes(boxes, 16 / 9, 10);
    const width = Math.max(...result.map((b) => b.x + b.w)) - Math.min(...result.map((b) => b.x));
    const height = Math.max(...result.map((b) => b.y + b.h)) - Math.min(...result.map((b) => b.y));
    expect(width / height).toBeGreaterThan(1.1);
    expect(width / height).toBeLessThan(2.8);
    // compact: no more than about 1.6x the area the boxes themselves need
    expect(width * height).toBeLessThan(30 * 98 * 98 * 1.6);
  });

  it("is deterministic", () => {
    const boxes = [{ w: 400, h: 300 }, { w: 88, h: 88 }, { w: 120, h: 200 }, { w: 88, h: 88 }];
    expect(packAround(boxes, 1.5, 12)).toEqual(packAround(boxes, 1.5, 12));
  });
});
