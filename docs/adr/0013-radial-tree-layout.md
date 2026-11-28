# 0013. Radial tree layout instead of forces

- Status: Accepted
- Date: 2026-11-28

## Context

ADR 0008 laid out each connected group of ideas with a force-directed layout (`cytoscape-fcose`). It started from random positions, or from the previous wave's positions, and settled into whatever tangle it began near. Branches crossed each other, which made "who answered whom" hard to follow. The drawn graph is almost always a forest: view_model's `keepConnected` hides weak edges only where that leaves each group connected, so most groups are trees.

Measured on real threads, drawn with demo models (crossings between drawn edges):

| layout | 68 comments | 276 comments |
| --- | --- | --- |
| fcose from random positions (ADR 0008) | 1–4 | 30–48 |
| Cytoscape's built-in `breadthfirst` with `circle: true` | 12 | 90 |
| radial start, then fcose | 0 | 12–27 |
| **radial tree alone** | **0** | **13** |

`breadthfirst` spaces each ring evenly instead of keeping a branch together, so branches drift away from their parents. Running fcose after a radial start brings crossings back.

## Decision

Lay out each group as a radial tree (`radial.ts`), with no force simulation:

- The most-connected idea goes at the centre, and the rest follow a breadth-first spanning tree from it.
- Each branch gets a slice of the circle proportional to its leaf count.
- Ring radii are sized so the ideas actually on each ring fit with room between them. Crowded neighbours are spread apart along the ring with the smallest moves that keep their order (isotonic regression).
- A branch moves with its parent. Each idea stays within the angle at which its edge would dip back inside the parent's ring.

The packing of groups toward the canvas's shape and the capped stretch to fill it (ADR 0008) are kept. `cytoscape-fcose` is removed.

## Consequences

Branches read as straight spokes from their hub, and crossings drop sharply. A few remain on large, bushy groups, where spreading a crowded ring bends a branch across its neighbour's. The layout is a pure function of the graph, so the same thread always draws the same way. As waves arrive, circles are no longer kept where they were, so the drawing can shift between waves as branches gain ideas. Unconnected ideas and edges that close a cycle are not placed specially: a cycle edge may cross others.
