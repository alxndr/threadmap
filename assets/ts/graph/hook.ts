// LiveView hook that draws the idea graph with Cytoscape.js. All display
// rules live in view_model.ts; this file only maps the view onto Cytoscape
// and forwards clicks to the server.

import cytoscape, { type Collection, type Core, type ElementDefinition } from "cytoscape";
import dagre from "cytoscape-dagre";
import { loadResult, saveResult } from "./cache";
import { packBoxes } from "./pack";
import type { GraphPayload } from "./types";
import { buildView, DEFAULT_MIN_EDGE_WEIGHT, type GraphView } from "./view_model";

cytoscape.use(dagre);

interface HookContext {
  el: HTMLElement;
  pushEvent(event: string, payload: object): void;
  handleEvent(event: string, callback: (payload: any) => void): void;
}

type GraphHook = HookContext & {
  cy?: Core;
  resizeObserver?: ResizeObserver;
  payload?: GraphPayload;
  minWeight: number;
  render(fit: boolean): void;
};

const LIGHT = {
  node: "#f4f4f5", border: "#71717a", text: "#18181b", accent: "#4f46e5", edge: "#52525b", background: "#ffffff",
};
const DARK = {
  node: "#27272a", border: "#a1a1aa", text: "#f4f4f5", accent: "#818cf8", edge: "#a1a1aa", background: "#1d232a",
};

// The layout's theme toggle sets data-theme; "system" follows the OS.
function isDark(): boolean {
  const theme = document.documentElement.getAttribute("data-theme");
  if (theme === "dark") return true;
  if (theme === "light") return false;
  return window.matchMedia?.("(prefers-color-scheme: dark)").matches ?? false;
}

const NODE_SIZE = 88;
const GAP = 48;
// A fitted small graph would otherwise blow up to giant circles.
const MAX_FIT_ZOOM = 1.4;

const lineStyle: Record<string, string> = { rebuts: "solid", extends: "dashed", asks: "dotted", folded: "solid" };

export const ThreadGraph = {
  mounted(this: GraphHook) {
    this.minWeight = Number(this.el.dataset.minWeight ?? DEFAULT_MIN_EDGE_WEIGHT);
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

    this.cy.on("tap", "node", (event) => {
      const data = event.target.data();
      if (data.kind === "idea") this.pushEvent("open_idea", { id: data.ideaId });
      else this.pushEvent("open_folded", { under: data.under });
    });

    this.cy.on("tap", "edge", (event) => {
      const data = event.target.data();
      if (data.type === "folded") this.pushEvent("open_folded", { under: data.under });
      else this.pushEvent("open_edge", { from: data.fromIdea, to: data.toIdea });
    });

    this.cy.on("mouseover", "node", (event) => (canvas.title = event.target.data("hoverTitle")));
    this.cy.on("mouseout", "node", () => (canvas.title = ""));

    this.handleEvent("graph:update", (payload: GraphPayload) => {
      const first = !this.payload;
      this.payload = payload;
      this.render(first || payload.final);
      if (payload.final) saveResult(payload);
    });

    this.handleEvent("graph:min_weight", ({ value }: { value: number }) => {
      this.minWeight = value;
      this.render(false);
    });

    this.handleEvent("graph:highlight", ({ ids }: { ids: number[] }) => {
      const wanted = new Set(ids);
      this.cy?.nodes().forEach((node) => {
        node.toggleClass("match", wanted.has(node.data("ideaId")));
      });
    });

    this.handleEvent("graph:reset", () => this.cy && fitCapped(this.cy));

    this.handleEvent("cache:lookup", ({ key }: { key: string }) => {
      const cached = loadResult(key);
      this.pushEvent("cache_result", { payload: cached?.payload ?? null });
    });
  },

  render(this: GraphHook, fit: boolean) {
    if (!this.cy || !this.payload) return;
    const view = buildView(this.payload, this.minWeight);
    this.cy.resize();
    this.cy.elements().remove();
    this.cy.add(toElements(view));
    layoutPacked(this.cy, canvasOf(this.el));
    if (fit) fitCapped(this.cy);
    this.pushEvent("graph_rendered", { hiddenEdges: view.hiddenEdgeCount });
  },

  destroyed(this: GraphHook) {
    this.resizeObserver?.disconnect();
    this.cy?.destroy();
  },
};

const canvasOf = (el: HTMLElement) => el.querySelector<HTMLElement>("[data-canvas]") ?? el;

// Lays out each connected group of ideas on its own (layered: responses below
// what they answer), then packs the groups into rows that fill the canvas,
// busiest conversations first, instead of dagre's single long row.
function layoutPacked(cy: Core, container: HTMLElement) {
  const groups = cy
    .elements()
    .components()
    .map((group) => ({ group, comments: sumComments(group), firstId: firstNodeId(group) }))
    .sort((a, b) => b.comments - a.comments || a.firstId.localeCompare(b.firstId))
    .map(({ group }) => group);

  const boxes = groups.map((group) => {
    group.layout({ name: "dagre", rankDir: "BT", nodeSep: 36, rankSep: 72, fit: false, animate: false } as any).run();
    const box = group.boundingBox({ includeLabels: false });
    return { group, box };
  });

  const aspect = container.clientWidth > 0 && container.clientHeight > 0 ? container.clientWidth / container.clientHeight : 16 / 9;
  const offsets = packBoxes(boxes.map(({ box }) => ({ w: box.w, h: box.h })), aspect, GAP);

  boxes.forEach(({ group, box }, i) => {
    group.nodes().positions((node) => {
      const position = node.position();
      return { x: position.x - box.x1 + offsets[i].x, y: position.y - box.y1 + offsets[i].y };
    });
  });
}

function fitCapped(cy: Core) {
  cy.fit(undefined, 30);
  if (cy.zoom() > MAX_FIT_ZOOM) {
    cy.zoom(MAX_FIT_ZOOM);
    cy.center();
  }
}

const sumComments = (group: Collection) => group.nodes().reduce((sum, node) => sum + (node.data("comments") ?? 0), 0);
const firstNodeId = (group: Collection) => group.nodes().map((node) => node.id()).sort()[0] ?? "";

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
