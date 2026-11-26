// LiveView hook that draws the idea graph with Cytoscape.js. All display
// rules live in view_model.ts; this file only maps the view onto Cytoscape
// and forwards clicks to the server.

import cytoscape, { type Core, type ElementDefinition } from "cytoscape";
import dagre from "cytoscape-dagre";
import { loadResult, saveResult } from "./cache";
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
  payload?: GraphPayload;
  minWeight: number;
  render(fit: boolean): void;
};

const lineStyle: Record<string, string> = { rebuts: "solid", extends: "dashed", asks: "dotted", folded: "solid" };

export const ThreadGraph = {
  mounted(this: GraphHook) {
    this.minWeight = Number(this.el.dataset.minWeight ?? DEFAULT_MIN_EDGE_WEIGHT);
    const canvas = this.el.querySelector<HTMLElement>("[data-canvas]") ?? this.el;
    const css = getComputedStyle(document.documentElement);
    const color = (name: string, fallback: string) => css.getPropertyValue(name).trim() || fallback;

    this.cy = cytoscape({
      container: canvas,
      wheelSensitivity: 0.3,
      style: [
        {
          selector: "node",
          style: {
            shape: "round-rectangle",
            width: 190,
            height: 64,
            "background-color": color("--color-base-200", "#f3f4f6"),
            "border-width": 1,
            "border-color": color("--color-base-content", "#374151"),
            "border-opacity": 0.35,
            label: "data(display)",
            "text-wrap": "wrap",
            "text-max-width": "175px",
            "text-valign": "center",
            "font-size": 11,
            color: color("--color-base-content", "#111827"),
          },
        },
        { selector: "node[kind = 'folded']", style: { "border-style": "dashed", "background-opacity": 0.5 } },
        { selector: "node.match", style: { "border-width": 3, "border-color": color("--color-primary", "#2563eb"), "border-opacity": 1 } },
        { selector: "node:selected", style: { "border-width": 3, "border-opacity": 1 } },
        {
          selector: "edge",
          style: {
            "curve-style": "bezier",
            "target-arrow-shape": "triangle",
            "line-color": color("--color-base-content", "#6b7280"),
            "target-arrow-color": color("--color-base-content", "#6b7280"),
            "line-opacity": 0.55,
            width: "data(width)",
            "line-style": "data(lineStyle)" as any,
            label: "data(label)",
            "font-size": 9,
            "text-background-color": color("--color-base-100", "#ffffff"),
            "text-background-opacity": 1,
            color: color("--color-base-content", "#374151"),
          },
        },
        { selector: "edge[?twoHeaded]", style: { "source-arrow-shape": "triangle", "source-arrow-color": color("--color-base-content", "#6b7280") } },
        { selector: "edge[type = 'folded']", style: { "line-opacity": 0.3 } },
      ],
    });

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

    this.cy.on("mouseover", "node", (event) => (canvas.title = event.target.data("countTitle")));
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

    this.handleEvent("graph:reset", () => this.cy?.fit(undefined, 30));

    this.handleEvent("cache:lookup", ({ key }: { key: string }) => {
      const cached = loadResult(key);
      this.pushEvent("cache_result", { payload: cached?.payload ?? null });
    });
  },

  render(this: GraphHook, fit: boolean) {
    if (!this.cy || !this.payload) return;
    const view = buildView(this.payload, this.minWeight);
    this.cy.elements().remove();
    this.cy.add(toElements(view));
    this.cy.layout({ name: "dagre", rankDir: "BT", nodeSep: 30, rankSep: 70, fit, padding: 30 } as any).run();
    this.pushEvent("graph_rendered", { hiddenEdges: view.hiddenEdgeCount });
  },

  destroyed(this: GraphHook) {
    this.cy?.destroy();
  },
};

function toElements(view: GraphView): ElementDefinition[] {
  const nodes: ElementDefinition[] = view.nodes.map((node) => ({
    group: "nodes",
    data: {
      id: node.id,
      kind: node.kind,
      ideaId: node.ideaId,
      under: node.folded?.under,
      display: node.kind === "idea" ? `${node.label}\n${node.countLabel}` : node.label,
      countTitle: node.countTitle,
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
