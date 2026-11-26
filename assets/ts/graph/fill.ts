// The "gas filling a container" step: after the force layout settles, widen the
// spacing in the layout's short direction until its shape matches the canvas.
// Pure, so it is unit-tested; the hook applies the result to node positions.

export interface Point {
  x: number;
  y: number;
}

// Beyond this, stretching turns a genuinely linear structure into a misleading
// cloud and spreads edges apart for nothing; the leftover space stays empty.
const MAX_STRETCH = 3;

/**
 * Scales positions along one axis (never shrinking either) so the bounding
 * box's width / height approaches `targetAspect`, by at most a factor of 3.
 * Node sizes are untouched, and since distances only grow, nodes that did not
 * overlap still do not.
 */
export function stretchToAspect(points: Point[], targetAspect: number): Point[] {
  if (points.length < 2) return points;

  const xs = points.map((p) => p.x);
  const ys = points.map((p) => p.y);
  const minX = Math.min(...xs);
  const minY = Math.min(...ys);
  const width = Math.max(...xs) - minX;
  const height = Math.max(...ys) - minY;
  if (width === 0 || height === 0) return points;

  const aspect = width / height;
  const scaleX = aspect < targetAspect ? Math.min(targetAspect / aspect, MAX_STRETCH) : 1;
  const scaleY = aspect > targetAspect ? Math.min(aspect / targetAspect, MAX_STRETCH) : 1;

  return points.map((p) => ({ x: minX + (p.x - minX) * scaleX, y: minY + (p.y - minY) * scaleY }));
}

export interface Size {
  w: number;
  h: number;
}

interface Rect {
  x1: number;
  y1: number;
  x2: number;
  y2: number;
}

/**
 * Packs groups of the graph tightly, like a gas filling a container: the first
 * box sits at the origin, and each next box goes to the free spot, touching a
 * side of one already placed, that keeps the whole picture smallest once
 * fitted to a canvas of `targetAspect` (width / height). Callers pass the
 * largest group first. Returns each box's centre. Deterministic.
 */
export function packAround(boxes: Size[], targetAspect: number, gap: number): Point[] {
  const placed: Rect[] = [];
  const centres: Point[] = [];
  let bounds: Rect | null = null;

  for (const box of boxes) {
    const halfW = box.w / 2;
    const halfH = box.h / 2;
    const candidates: Point[] = placed.length === 0 ? [{ x: 0, y: 0 }] : touchingSpots(placed, halfW, halfH, gap);

    let best: { centre: Point; cost: number; distance: number } | null = null;
    for (const centre of candidates) {
      const rect = { x1: centre.x - halfW, y1: centre.y - halfH, x2: centre.x + halfW, y2: centre.y + halfH };
      if (placed.some((other) => overlaps(rect, other, gap))) continue;

      const union = bounds ? unite(bounds, rect) : rect;
      // The size of the picture once scaled to fit the canvas.
      const cost = Math.max(union.x2 - union.x1, (union.y2 - union.y1) * targetAspect);
      const distance = centre.x * centre.x + centre.y * centre.y;
      if (!best || cost < best.cost - 1e-6 || (Math.abs(cost - best.cost) <= 1e-6 && distance < best.distance)) {
        best = { centre, cost, distance };
      }
    }

    // A free spot always exists beside the outermost box, so best is set.
    const centre = best!.centre;
    const rect = { x1: centre.x - halfW, y1: centre.y - halfH, x2: centre.x + halfW, y2: centre.y + halfH };
    placed.push(rect);
    bounds = bounds ? unite(bounds, rect) : rect;
    centres.push(centre);
  }

  return centres;
}

// Spots where a box would touch a side of a placed box: centred on that side,
// or aligned with either end of it.
function touchingSpots(placed: Rect[], halfW: number, halfH: number, gap: number): Point[] {
  const spots: Point[] = [];
  for (const r of placed) {
    const ys = [(r.y1 + r.y2) / 2, r.y1 + halfH, r.y2 - halfH];
    const xs = [(r.x1 + r.x2) / 2, r.x1 + halfW, r.x2 - halfW];
    for (const y of ys) {
      spots.push({ x: r.x2 + gap + halfW, y }, { x: r.x1 - gap - halfW, y });
    }
    for (const x of xs) {
      spots.push({ x, y: r.y2 + gap + halfH }, { x, y: r.y1 - gap - halfH });
    }
  }
  return spots;
}

function overlaps(a: Rect, b: Rect, gap: number): boolean {
  const eps = 1e-6;
  return a.x1 < b.x2 + gap - eps && b.x1 < a.x2 + gap - eps && a.y1 < b.y2 + gap - eps && b.y1 < a.y2 + gap - eps;
}

function unite(a: Rect, b: Rect): Rect {
  return { x1: Math.min(a.x1, b.x1), y1: Math.min(a.y1, b.y1), x2: Math.max(a.x2, b.x2), y2: Math.max(a.y2, b.y2) };
}
