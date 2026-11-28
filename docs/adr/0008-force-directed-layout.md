# 0008. Force-directed layout that fills the canvas

- Status: Superseded by 0013 (the force layout; packing and stretching are kept)
- Date: 2026-11-26

## Context

ADR 0006 drew the graph with a layered (dagre) layout and left the layout open, as the PRD does ("layered, force-directed, radial or semantic map?"). On real threads the layered layout wasted most of the canvas: every idea without edges shared one rank, so a mostly-unconnected thread became one long row, and once trees were kept connected (spanning-forest edge hiding) a 253-comment thread became one wide, shallow band. Fitting either to the screen zoomed out until the counts were unreadable. The product owner asked for the graph to fill the available space "like a gas filling a container".

## Decision

- Lay out each connected group of ideas with a force-directed layout (`cytoscape-fcose`): linked ideas attract like springs, every circle repels the others.
- Pack the groups tightly, largest first: each next group goes to the free spot, touching a group already placed, that keeps the whole picture smallest once fitted to the canvas's aspect ratio (`packAround` in `assets/ts/graph/fill.ts`). Unlinked ideas are one-circle groups that fill the gaps.
- Stretch the spacing along the short axis to match the canvas's shape, at most 3x and never shrinking (`stretchToAspect`), so circles that did not overlap still do not.
- After the first wave, layouts start from the previous positions, so the graph grows instead of reshuffling.
- `cytoscape-layout-utilities` (fcose's own component packing) was tried and dropped: it threw an opaque error on a real 253-comment thread.

## Consequences

The graph uses the canvas and stays readable at its fitted zoom on threads of a few hundred comments. The layered view's implicit direction (responses below what they answer) is gone; arrows alone carry direction. Force layouts are not fully deterministic across browsers, so the same payload can be drawn slightly differently; the payload itself is still deterministic and tested. The PRD's layout open question is answered for now; a radial or semantic map remains possible later.
