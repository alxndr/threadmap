// Positions for one connected group of ideas, laid out as a radial tree
// (ADR 0013): the most-connected idea at the centre, each branch in its own
// slice of the circle sized by how many ideas it holds, deeper ideas further
// out. Branches mostly stay in their own slice, so few edges cross. Pure, so
// it is unit-tested; the hook applies it.

import type { Point } from "./fill";

export interface Link {
  source: string;
  target: string;
}

/**
 * Positions for `nodeIds` (one connected group) around (0, 0). Rings are at
 * least `ringGap` apart, and each ring is pushed out until every idea on it
 * is at least `spacing` from its neighbours on the ring, so circles never overlap.
 * Edges are read as undirected. Deterministic: the centre is the node with the
 * most links (ties: lowest ID), and children are visited in ID order.
 */
export function radialTree(
  nodeIds: string[],
  links: Link[],
  ringGap: number,
  spacing: number = ringGap,
): Map<string, Point> {
  const positions = new Map<string, Point>();
  if (nodeIds.length === 0) return positions;

  const neighbours = new Map<string, string[]>(nodeIds.map((id) => [id, []]));
  for (const link of links) {
    if (!neighbours.has(link.source) || !neighbours.has(link.target) || link.source === link.target) continue;
    neighbours.get(link.source)!.push(link.target);
    neighbours.get(link.target)!.push(link.source);
  }
  for (const list of neighbours.values()) list.sort();

  const centre = [...nodeIds].sort(
    (a, b) => neighbours.get(b)!.length - neighbours.get(a)!.length || a.localeCompare(b),
  )[0];

  // Breadth-first spanning tree from the centre, so each idea sits at its
  // shortest distance from it.
  const children = new Map<string, string[]>(nodeIds.map((id) => [id, []]));
  const depth = new Map<string, number>([[centre, 0]]);
  const queue = [centre];
  while (queue.length > 0) {
    const current = queue.shift()!;
    for (const next of neighbours.get(current)!) {
      if (depth.has(next)) continue;
      depth.set(next, depth.get(current)! + 1);
      children.get(current)!.push(next);
      queue.push(next);
    }
  }

  // A branch's slice of the circle is proportional to its leaf count.
  const leaves = new Map<string, number>();
  const countLeaves = (id: string): number => {
    const kids = children.get(id)!;
    const count = kids.length === 0 ? 1 : kids.reduce((sum, kid) => sum + countLeaves(kid), 0);
    leaves.set(id, count);
    return count;
  };
  countLeaves(centre);

  // Each idea's slice of the circle: its children share it by leaf count.
  const slices = new Map<string, { from: number; to: number }>();
  const slice = (id: string, from: number, to: number) => {
    slices.set(id, { from, to });
    let start = from;
    for (const kid of children.get(id)!) {
      const share = ((to - from) * leaves.get(kid)!) / leaves.get(id)!;
      slice(kid, start, start + share);
      start += share;
    }
  };
  slice(centre, 0, 2 * Math.PI);

  // Ring radii: at least ringGap past the previous ring, and wide enough for
  // the ideas actually on the ring to sit `spacing` apart (a regular polygon
  // with sides of `spacing` has radius spacing / (2·sin(π/n))).
  const rings: string[][] = [];
  for (const id of slices.keys()) (rings[depth.get(id)!] ??= []).push(id);
  const ringRadius = [0];
  for (let ring = 1; ring < rings.length; ring++) {
    const count = rings[ring].length;
    const polygonRadius = count < 2 ? 0 : spacing / (2 * Math.sin(Math.PI / count));
    ringRadius.push(Math.max(ringRadius[ring - 1] + ringGap, polygonRadius));
  }

  // Each idea aims for the middle of its slice, then crowded neighbours on a
  // ring are spread apart without changing their order. Tree edges only join
  // neighbouring rings, and nested slices order each ring like the one inside
  // it, so keeping the order keeps the edges from crossing.
  // A branch moves with its parent: each idea's wanted angle is its slice's
  // middle plus however far spreading moved its parent.
  const parentOf = new Map<string, string>();
  for (const [id, kids] of children) for (const kid of kids) parentOf.set(kid, id);
  const moved = new Map<string, number>([[centre, 0]]);

  positions.set(centre, { x: 0, y: 0 });
  for (let ring = 1; ring < rings.length; ring++) {
    const radius = ringRadius[ring];
    const minGap = 2 * Math.asin(Math.min(1, spacing / (2 * radius)));
    // An edge whose ends differ in angle by more than acos(inner / outer)
    // dips back inside the parent's ring and cuts across its neighbours'
    // edges, so each idea stays within that angle of its parent.
    const reach = ring === 1 ? Math.PI : Math.acos(ringRadius[ring - 1] / radius) * 0.95;
    const wanted = rings[ring].map((id) => {
      const { from, to } = slices.get(id)!;
      const middle = (from + to) / 2;
      const parent = parentOf.get(id)!;
      const angle = middle + moved.get(parent)!;
      const parentAngle = (slices.get(parent)!.from + slices.get(parent)!.to) / 2 + moved.get(parent)!;
      const clamped = parentAngle + Math.max(-reach, Math.min(reach, angle - parentAngle));
      return { id, middle, angle: clamped };
    });
    for (const { id, middle, angle } of spreadOnCircle(wanted, minGap)) {
      moved.set(id, angle - middle);
      positions.set(id, { x: radius * Math.cos(angle), y: radius * Math.sin(angle) });
    }
  }

  // Ideas not reachable from the centre (not one group after all) go on an
  // outer ring rather than being lost.
  const outer = nodeIds.filter((id) => !positions.has(id)).sort();
  const outerRadius = ringRadius[ringRadius.length - 1] + ringGap;
  outer.forEach((id, index) => {
    const angle = (2 * Math.PI * index) / outer.length;
    positions.set(id, { x: outerRadius * Math.cos(angle), y: outerRadius * Math.sin(angle) });
  });

  return positions;
}

/**
 * Moves angles on a circle as little as possible (least squares), keeping
 * their circular order, so neighbours are at least `minGap` radians apart.
 * Assumes the gaps fit (count × minGap ≤ 2π). The circle is cut open at the
 * widest existing gap; crowded runs then spread around their own average, and
 * ideas with room stay where they are.
 */
export function spreadOnCircle<T extends { angle: number }>(items: T[], minGap: number): T[] {
  if (items.length < 2) return items;
  const full = 2 * Math.PI;
  const sorted = [...items]
    .map((item) => ({ ...item, angle: ((item.angle % full) + full) % full }))
    .sort((a, b) => a.angle - b.angle);

  // Start just after the widest gap, so the cut falls where there is room.
  let widest = 0;
  let start = 0;
  sorted.forEach((item, index) => {
    const next = sorted[(index + 1) % sorted.length];
    const gap = (next.angle - item.angle + full) % full || full;
    if (gap > widest) [widest, start] = [gap, (index + 1) % sorted.length];
  });
  const ordered = [...sorted.slice(start), ...sorted.slice(0, start)];
  const wanted = ordered.map((item, index) => item.angle + (index > 0 && item.angle < ordered[0].angle ? full : 0));

  // With shifted = angle − index·minGap, "each at least minGap after the last"
  // becomes "never decreasing": an isotonic regression, solved by pooling
  // adjacent runs that violate it into their average.
  const pools: { sum: number; count: number }[] = [];
  wanted.forEach((angle, index) => {
    pools.push({ sum: angle - index * minGap, count: 1 });
    while (pools.length > 1) {
      const last = pools[pools.length - 1];
      const previous = pools[pools.length - 2];
      if (previous.sum / previous.count <= last.sum / last.count) break;
      pools.splice(-2, 2, { sum: previous.sum + last.sum, count: previous.count + last.count });
    }
  });
  const shifted = pools.flatMap((pool) => Array(pool.count).fill(pool.sum / pool.count) as number[]);

  return ordered.map((item, index) => ({ ...item, angle: shifted[index] + index * minGap }));
}
