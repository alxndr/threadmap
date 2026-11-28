import { describe, expect, it } from "vitest";
import type { Point } from "./fill";
import { radialTree, spreadOnCircle, type Link } from "./radial";

// Do segments p1-p2 and q1-q2 cross at a point inside both (not at a shared end)?
function cross(p1: Point, p2: Point, q1: Point, q2: Point): boolean {
  const side = (a: Point, b: Point, c: Point) => (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
  const d1 = side(q1, q2, p1);
  const d2 = side(q1, q2, p2);
  const d3 = side(p1, p2, q1);
  const d4 = side(p1, p2, q2);
  return d1 * d2 < -1e-9 && d3 * d4 < -1e-9;
}

function crossings(links: Link[], at: Map<string, Point>): number {
  let count = 0;
  for (let i = 0; i < links.length; i++)
    for (let j = i + 1; j < links.length; j++) {
      const [a, b] = [links[i], links[j]];
      if (new Set([a.source, a.target, b.source, b.target]).size < 4) continue;
      if (cross(at.get(a.source)!, at.get(a.target)!, at.get(b.source)!, at.get(b.target)!)) count++;
    }
  return count;
}

// A deterministic, bushy random tree: node i links to a parent below it.
function tree(size: number, seed: number): { ids: string[]; links: Link[] } {
  let state = seed;
  const random = () => ((state = (state * 1103515245 + 12345) % 2 ** 31) / 2 ** 31);
  const ids = Array.from({ length: size }, (_, i) => `idea:${i + 1}`);
  const links = ids.slice(1).map((id, i) => ({ source: id, target: ids[Math.floor(random() * (i + 1))] }));
  return { ids, links };
}

describe("radialTree", () => {
  it("puts the most-connected idea at the centre", () => {
    const links = ["b", "c", "d"].map((id) => ({ source: id, target: "a" }));
    const at = radialTree(["a", "b", "c", "d"], links, 100);
    expect(at.get("a")).toEqual({ x: 0, y: 0 });
  });

  it("spreads crowded angles apart without reordering them", () => {
    const spread = spreadOnCircle(
      [0.1, 0.11, 0.12, 3].map((angle, index) => ({ id: index, angle })),
      0.2,
    );
    expect(spread.map((item) => item.id)).toEqual([0, 1, 2, 3]);
    for (let i = 1; i < 3; i++) expect(spread[i].angle - spread[i - 1].angle).toBeGreaterThanOrEqual(0.2 - 1e-9);
    expect(spread[3].angle).toBeCloseTo(3);
  });

  it("places every idea, one ring per step from the centre", () => {
    const at = radialTree(["a", "b", "c"], [{ source: "b", target: "a" }, { source: "c", target: "b" }], 100);
    expect(at.size).toBe(3);
    expect(Math.hypot(at.get("a")!.x, at.get("a")!.y)).toBeCloseTo(100);
    expect(Math.hypot(at.get("c")!.x, at.get("c")!.y)).toBeCloseTo(100);
    expect(at.get("b")).toEqual({ x: 0, y: 0 });
  });

  it("lays out bushy trees with a small fraction of a random layout's crossings", () => {
    // Crowded rings are spread apart, which can bend a branch across a
    // neighbour's, so a few crossings remain (1–9 per 40-idea tree here).
    let radial = 0;
    let scattered = 0;
    for (const seed of [1, 2, 3, 4, 5]) {
      const { ids, links } = tree(40, seed);
      radial += crossings(links, radialTree(ids, links, 100, 90));
      let state = seed;
      const random = () => ((state = (state * 1103515245 + 12345) % 2 ** 31) / 2 ** 31);
      scattered += crossings(links, new Map(ids.map((id) => [id, { x: random() * 1000, y: random() * 1000 }])));
    }
    expect(radial * 10).toBeLessThan(scattered);
  });

  it("lays out a hub with simple branches with no crossings", () => {
    const ids = ["hub", ...Array.from({ length: 8 }, (_, i) => `r${i}`), ...Array.from({ length: 8 }, (_, i) => `s${i}`)];
    const links = [
      ...Array.from({ length: 8 }, (_, i) => ({ source: `r${i}`, target: "hub" })),
      ...Array.from({ length: 8 }, (_, i) => ({ source: `s${i}`, target: `r${i}` })),
    ];
    expect(crossings(links, radialTree(ids, links, 100, 90))).toBe(0);
  });

  it("pushes crowded rings out so no two ideas are closer than the spacing", () => {
    // a hub with 40 direct replies, some with replies of their own
    const ids = ["hub", ...Array.from({ length: 40 }, (_, i) => `r${i}`), "x1", "x2"];
    const links = [
      ...ids.slice(1, 41).map((id) => ({ source: id, target: "hub" })),
      { source: "x1", target: "r3" },
      { source: "x2", target: "r3" },
    ];
    const at = [...radialTree(ids, links, 100, 90).values()];
    for (let i = 0; i < at.length; i++)
      for (let j = i + 1; j < at.length; j++)
        expect(Math.hypot(at[i].x - at[j].x, at[i].y - at[j].y)).toBeGreaterThanOrEqual(90 - 1e-6);
  });

  it("is deterministic and keeps unreachable ideas", () => {
    const { ids, links } = tree(20, 7);
    expect(radialTree(ids, links, 100)).toEqual(radialTree(ids, links, 100));
    expect(radialTree([...ids, "idea:99"], links, 100).has("idea:99")).toBe(true);
  });
});
