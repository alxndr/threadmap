// LiveView hook that draws the idea graph with Cytoscape.js and, from the
// payload the browser holds, opens popups and runs search locally (ADR 0009).
// Display rules live in view_model.ts and panels.ts; this file only wires them
// to Cytoscape, the popup and the browser cache.

import cytoscape, { type Collection, type Core, type ElementDefinition } from "cytoscape";
import fcose from "cytoscape-fcose";
import { clearLegacy, loadResult, purgeExpired, saveResult } from "./cache";
import { packAround, stretchToAspect } from "./fill";
import { edgePanel, foldedPanel, ideaPanel, searchIdeas, type Panel } from "./panels";
import { closePopup, showPopup } from "./popup";
import { loadVisited, purgeVisited, saveVisited } from "./visited";
import type { GraphPayload } from "./types";
import { buildView, DEFAULT_MIN_EDGE_WEIGHT, foldedNodeId, ideaNodeId, type GraphView } from "./view_model";

cytoscape.use(fcose);

interface HookContext {
  el: HTMLElement;
  pushEvent(event: string, payload: object): void;
  handleEvent(event: string, callback: (payload: any) => void): void;
}

type GraphHook = HookContext & {
  cy?: Core;
  resizeObserver?: ResizeObserver;
  payload?: GraphPayload;
  // Circles whose popup the reader has opened, by node ID (visited.ts).
  visited: Set<string>;
  minWeight: number;
  render(fit: boolean): void;
};

const LIGHT = {
  node: "#f4f4f5", border: "#71717a", text: "#18181b", accent: "#4f46e5", edge: "#52525b", background: "#ffffff",
  visitedText: "#71717a",
};
const DARK = {
  node: "#27272a", border: "#a1a1aa", text: "#f4f4f5", accent: "#818cf8", edge: "#a1a1aa", background: "#1d232a",
  visitedText: "#a1a1aa",
};

// The layout's theme toggle sets data-theme; "system" follows the OS.
function isDark(): boolean {
  const theme = document.documentElement.getAttribute("data-theme");
  if (theme === "dark") return true;
  if (theme === "light") return false;
  return window.matchMedia?.("(prefers-color-scheme: dark)").matches ?? false;
}

const NODE_SIZE = 88;
// A fitted small graph would otherwise blow up to giant circles.
const MAX_FIT_ZOOM = 1.4;

const lineStyle: Record<string, string> = { rebuts: "solid", extends: "dashed", asks: "dotted", folded: "solid" };

export const ThreadGraph = {
  mounted(this: GraphHook) {
    this.minWeight = Number(this.el.dataset.minWeight ?? DEFAULT_MIN_EDGE_WEIGHT);
    this.visited = new Set();
    const canvas = this.el.querySelector<HTMLElement>("[data-canvas]") ?? this.el;
    // Cytoscape cannot parse the theme's oklch() colours, so use explicit palettes.
    const palette = isDark() ? DARK : LIGHT;
    const color = (name: keyof typeof LIGHT, _fallback?: string) => palette[name];

    this.cy = cytoscape({
      container: canvas,
      wheelSensitivity: 0.3,
      style: [
        {
          selector: "node",
          style: {
            // Uniform circles holding only "people / comments" (PRD: size never
            // encodes popularity); the label shows on hover and in the popup.
            shape: "ellipse",
            width: NODE_SIZE,
            height: NODE_SIZE,
            "background-color": color("node"),
            "border-width": 1,
            "border-color": color("border"),
            "border-opacity": 0.35,
            label: "data(display)",
            "text-wrap": "wrap",
            "text-max-width": `${NODE_SIZE - 8}px`,
            "text-valign": "center",
            "text-halign": "center",
            "font-size": 20,
            "font-weight": 600,
            color: color("text"),
          },
        },
        { selector: "node[kind = 'folded']", style: { "border-style": "dashed", "background-opacity": 0.5 } },
        // Opened before, like a visited link: italic, muted text, a fainter fill.
        {
          selector: "node.visited",
          style: { "font-style": "italic", "font-weight": 500, color: color("visitedText"), "background-opacity": 0.55 },
        },
        { selector: "node.match", style: { "border-width": 3, "border-color": color("accent"), "border-opacity": 1 } },
        { selector: "node:selected", style: { "border-width": 3, "border-opacity": 1 } },
        {
          selector: "edge",
          style: {
            "curve-style": "bezier",
            "target-arrow-shape": "triangle",
            "line-color": color("edge"),
            "target-arrow-color": color("edge"),
            "line-opacity": 0.55,
            width: "data(width)",
            "line-style": "data(lineStyle)" as any,
            label: "data(label)",
            "font-size": 13,
            "text-background-color": color("background"),
            "text-background-opacity": 1,
            color: color("border"),
          },
        },
        { selector: "edge[?twoHeaded]", style: { "source-arrow-shape": "triangle", "source-arrow-color": color("edge") } },
        { selector: "edge[type = 'folded']", style: { "line-opacity": 0.3 } },
      ],
    });

    // Exposed for debugging and browser tests, like window.liveSocket in app.js.
    (this.el as HTMLElement & { cy?: Core }).cy = this.cy;

    // The canvas may be hidden (zero-sized) when the hook mounts, and Cytoscape
    // caches its container size; re-measure and refit whenever it changes.
    this.resizeObserver = new ResizeObserver(() => {
      if (!this.cy || canvas.clientWidth === 0) return;
      this.cy.resize();
      fitCapped(this.cy);
    });
    this.resizeObserver.observe(canvas);

    const markVisited = (nodeId: string) => {
      if (!this.payload || this.visited.has(nodeId)) return;
      this.visited.add(nodeId);
      this.cy?.getElementById(nodeId).addClass("visited");
      saveVisited(this.payload.thread, this.visited);
    };

    const openIdea = (ideaId: number) => {
      const panel = this.payload && ideaPanel(this.payload, ideaId);
      if (!panel) return;
      markVisited(ideaNodeId(ideaId));
      open(panel);
    };

    const open = (panel: Panel) => showPopup(this.el, panel, { onOpenIdea: openIdea });

    this.cy.on("tap", "node", (event) => {
      if (!this.payload) return;
      const data = event.target.data();
      if (data.kind === "idea") return openIdea(data.ideaId);
      const panel = foldedPanel(this.payload, data.under);
      if (!panel) return;
      markVisited(foldedNodeId(data.under));
      open(panel);
    });

    this.cy.on("tap", "edge", (event) => {
      if (!this.payload) return;
      const data = event.target.data();
      const panel =
        data.type === "folded" ? foldedPanel(this.payload, data.under) : edgePanel(this.payload, data.fromIdea, data.toIdea);
      if (panel) open(panel);
    });

    this.cy.on("mouseover", "node", (event) => (canvas.title = event.target.data("hoverTitle")));
    this.cy.on("mouseout", "node", () => (canvas.title = ""));

    const show = (payload: GraphPayload) => {
      // A different thread starts from a clean slate, not the old positions.
      if (this.payload && this.payload.thread.id !== payload.thread.id) {
        this.cy?.elements().remove();
        closePopup();
      }
      const first = !this.payload || this.payload.thread.id !== payload.thread.id;
      if (first || this.payload?.thread.fetchedAt !== payload.thread.fetchedAt) this.visited = loadVisited(payload.thread);
      this.payload = payload;
      this.render(first || payload.final);
    };

    this.handleEvent("graph:update", (payload: GraphPayload) => {
      show(payload);
      if (payload.final) saveResult(payload);
    });

    this.handleEvent("graph:min_weight", ({ value }: { value: number }) => {
      this.minWeight = value;
      this.render(false);
    });

    this.handleEvent("graph:search", ({ q }: { q: string }) => {
      const wanted = new Set(this.payload ? searchIdeas(this.payload, q) : []);
      this.cy?.nodes().forEach((node) => {
        node.toggleClass("match", wanted.has(node.data("ideaId")));
      });
    });

    this.handleEvent("graph:reset", () => this.cy && fitCapped(this.cy));

    // A saved result is drawn straight from the browser's store; the server only
    // hears that it was found, plus the thread header it shows.
    clearLegacy();
    purgeExpired();
    purgeVisited();
    this.handleEvent("cache:lookup", async ({ platform, id }: { platform: string; id: string }) => {
      const cached = await loadResult(platform, id);
      if (cached) {
        show(cached.payload);
        this.pushEvent("cache_result", { found: true, thread: cached.payload.thread });
      } else {
        this.pushEvent("cache_result", { found: false });
      }
    });
  },

  render(this: GraphHook, fit: boolean) {
    if (!this.cy || !this.payload) return;
    const view = buildView(this.payload, this.minWeight);
    this.cy.resize();

    // Keep where existing circles were, so the next layout continues from there.
    const previous = new Map(this.cy.nodes().map((node) => [node.id(), { ...node.position() }] as const));
    this.cy.elements().remove();
    this.cy.add(toElements(view));
    this.cy.nodes().forEach((node) => {
      node.toggleClass("visited", this.visited.has(node.id()));
    });

    const incremental = previous.size > 0;
    if (incremental) {
      this.cy.nodes().forEach((node) => {
        const known = previous.get(node.id());
        const neighbour = node.neighborhood("node").filter((other) => previous.has(other.id())).first();
        const start = known ?? (neighbour.nonempty() ? previous.get(neighbour.id()) : undefined);
        if (start) node.position({ x: start.x + (known ? 0 : 20), y: start.y + (known ? 0 : 20) });
      });
    }

    layoutForces(this.cy, canvasOf(this.el), incremental);
    if (fit) fitCapped(this.cy);
    this.pushEvent("graph_rendered", { hiddenEdges: view.hiddenEdgeCount });
  },

  destroyed(this: GraphHook) {
    closePopup();
    this.resizeObserver?.disconnect();
    this.cy?.destroy();
  },
};

const canvasOf = (el: HTMLElement) => el.querySelector<HTMLElement>("[data-canvas]") ?? el;

// Force-directed layout (ADR 0008), applied like a gas filling a container:
// within each connected group, linked ideas pull together like springs and
// every circle pushes the others away; the groups are then packed tightly,
// largest first, toward the canvas's shape; finally spacing is stretched to
// fill it. After the first wave, layouts start from the previous positions,
// so the graph grows instead of reshuffling.
function layoutForces(cy: Core, container: HTMLElement, incremental: boolean) {
  const aspect =
    container.clientWidth > 0 && container.clientHeight > 0 ? container.clientWidth / container.clientHeight : 16 / 9;

  const groups = cy
    .elements()
    .components()
    .sort((a, b) => b.nodes().length - a.nodes().length || firstId(a).localeCompare(firstId(b)));

  for (const group of groups) {
    if (group.nodes().length < 2) continue;
    group.layout({
      name: "fcose",
      quality: "proof",
      randomize: !incremental,
      animate: false,
      fit: false,
      packComponents: false,
      nodeDimensionsIncludeLabels: false,
      nodeSeparation: NODE_SIZE,
      idealEdgeLength: () => NODE_SIZE * 1.4,
      nodeRepulsion: () => 9000,
      gravity: 0.4,
      numIter: 2500,
    } as any).run();
  }

  const boxes = groups.map((group) => group.nodes().boundingBox({ includeLabels: false }));
  const centres = packAround(boxes.map((box) => ({ w: box.w, h: box.h })), aspect, NODE_SIZE * 0.4);

  groups.forEach((group, i) => {
    const box = boxes[i];
    const dx = centres[i].x - (box.x1 + box.w / 2);
    const dy = centres[i].y - (box.y1 + box.h / 2);
    group.nodes().positions((node) => ({ x: node.position().x + dx, y: node.position().y + dy }));
  });

  const nodes = cy.nodes();
  const stretched = stretchToAspect(nodes.map((node) => ({ ...node.position() })), aspect);
  nodes.forEach((node, i) => {
    node.position(stretched[i]);
  });
}

const firstId = (group: Collection) => group.nodes().map((node) => node.id()).sort()[0] ?? "";

function fitCapped(cy: Core) {
  cy.fit(undefined, 30);
  if (cy.zoom() > MAX_FIT_ZOOM) {
    cy.zoom(MAX_FIT_ZOOM);
    cy.center();
  }
}


function toElements(view: GraphView): ElementDefinition[] {
  const nodes: ElementDefinition[] = view.nodes.map((node) => ({
    group: "nodes",
    data: {
      id: node.id,
      kind: node.kind,
      ideaId: node.ideaId,
      under: node.folded?.under,
      display: node.display,
      hoverTitle: node.hoverTitle,
      comments: node.comments,
    },
  }));

  const edges: ElementDefinition[] = view.edges.map((edge) => ({
    group: "edges",
    data: {
      id: edge.id,
      source: edge.source,
      target: edge.target,
      type: edge.type,
      label: edge.label,
      twoHeaded: edge.reverseCount !== undefined,
      lineStyle: lineStyle[edge.type],
      width: 1 + Math.log2(1 + edge.replyCount),
      fromIdea: Number(edge.source.split(":")[1]),
      toIdea: Number(edge.target.split(":")[1]),
      under: edge.type === "folded" ? Number(edge.target.split(":")[1]) : undefined,
    },
  }));

  return [...nodes, ...edges];
}
