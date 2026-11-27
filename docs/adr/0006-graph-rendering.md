# 0006. Graph rendering: Cytoscape.js, a pure view model, server-rendered panels

- Status: Accepted; its layout choice is superseded by [0008](0008-force-directed-layout.md), and its server-rendered panels by [0009](0009-panel-data-in-the-browser.md)
- Date: 2026-11-26

## Context

The PRD leaves the layout open (layered, force-directed, radial or semantic) and asks for pan and zoom, edge styles by relation type, two-headed edges for cycles, folded entries and a detail panel. The spec asks for Vitest tests of what the graph shows.

## Decision

- Draw with Cytoscape.js and the `cytoscape-dagre` layered layout (`rankDir: BT`, so ideas that are responded to sit above their responses). Cytoscape also supports force-directed layouts, so the layout prototype can swap the layout name without changing the rest.
- Keep every display rule (which nodes are drawn, folded labels such as "+7 more responses, 30 / 41", counts such as "12 / 19", two-headed merging, hiding edges under a minimum weight, routing folded leaves' edges through their entry) in `assets/ts/graph/view_model.ts`, a pure module covered by Vitest. The hook only maps the view onto Cytoscape and forwards clicks.
- Render the detail, edge and folded-entry panels in the LiveView (HEEx), because their content (members, excerpts, summaries, reply pairs) lives on the server.
- The browser caches only the final payload. A cached graph opens without the Confirm step, but its panels can show only what the payload holds until the reader refreshes, because the server keeps comments for an hour at most.

## Consequences

The bundle grows by Cytoscape (about 1.4 MB unminified in development). The layout question stays open and cheap to revisit. A cached result cannot show excerpts or summaries offline; caching member comments in the browser too would fix that at the cost of storing more comment text locally (PRD open question on retention).
