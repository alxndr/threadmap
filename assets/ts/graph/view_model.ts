// Turns a GraphPayload into what the graph draws: pure functions, no DOM, so
// every display rule is unit-tested.

import type { EdgePayload, FoldedPayload, GraphPayload, IdeaPayload, RelationType } from "./types";

// placeholder: edges with fewer reply pairs are hidden by default (PRD Graph model),
// but only where hiding them leaves every group of ideas connected (keepConnected)
export const DEFAULT_MIN_EDGE_WEIGHT = 2;

export interface NodeView {
  id: string; // "idea:12" or "folded:12" or "folded:unconnected"
  kind: "idea" | "folded";
  label: string;
  countLabel: string; // "12 / 19"
  countTitle: string; // "12 people across 19 comments"
  display: string; // the text inside the circle: "12 / 19", or "+7\n30 / 41" for a folded entry
  hoverTitle: string; // the idea's label, shown on hover since the circle holds only counts
  comments: number; // used to put the busiest conversations first when packing
  ideaId?: number;
  folded?: FoldedPayload;
  repliesToDeleted: number;
}

export interface EdgeView {
  id: string;
  source: string;
  target: string;
  type: RelationType | "folded";
  replyCount: number;
  // set when the reverse direction exists too: drawn as one two-headed edge
  reverseCount?: number;
  byType: Record<RelationType, number>;
  label: string;
}

export interface GraphView {
  nodes: NodeView[];
  edges: EdgeView[];
  hiddenEdgeCount: number;
}

// Labels are commenters' own sentences (ADR 0007), so long ones are shortened
// on the node; the full sentence shows in the detail panel.
export const NODE_LABEL_MAX = 90;

export function nodeLabel(label: string, max = NODE_LABEL_MAX): string {
  if (label.length <= max) return label;
  const cut = label.slice(0, max - 1);
  const lastSpace = cut.lastIndexOf(" ");
  return `${(lastSpace > max * 0.6 ? cut.slice(0, lastSpace) : cut).trimEnd()}…`;
}

export function countLabel(people: number, comments: number): string {
  return `${people} / ${comments}`;
}

export function countTitle(people: number, comments: number): string {
  const peopleWord = people === 1 ? "person" : "people";
  const commentWord = comments === 1 ? "comment" : "comments";
  return `${people} ${peopleWord} across ${comments} ${commentWord}`;
}

export function foldedLabel(entry: FoldedPayload): string {
  const count = entry.ideaIds.length;
  if (entry.under === "unconnected") {
    return `Unconnected ideas (${count}), ${countLabel(entry.people, entry.comments)}`;
  }
  const word = count === 1 ? "response" : "responses";
  return `+${count} more ${word}, ${countLabel(entry.people, entry.comments)}`;
}

/** "4 rebut, 3 ask": the full breakdown an edge panel shows. */
export function breakdownLabel(byType: Record<RelationType, number>): string {
  const names: Record<RelationType, string> = { rebuts: "rebut", extends: "extend", asks: "ask" };
  return (["rebuts", "extends", "asks"] as RelationType[])
    .filter((type) => byType[type] > 0)
    .map((type) => `${byType[type]} ${names[type]}`)
    .join(", ");
}

export const ideaNodeId = (id: number) => `idea:${id}`;
export const foldedNodeId = (under: number | "unconnected") => `folded:${under}`;

export function buildView(payload: GraphPayload, minEdgeWeight = DEFAULT_MIN_EDGE_WEIGHT): GraphView {
  const visibleIdeas = payload.ideas.filter((idea) => idea.visible).sort((a, b) => a.id - b.id);
  const visibleIds = new Set(visibleIdeas.map((idea) => idea.id));

  const nodes: NodeView[] = visibleIdeas.map((idea) => ideaNode(idea));
  for (const entry of payload.folded) {
    nodes.push({
      id: foldedNodeId(entry.under),
      kind: "folded",
      label: foldedLabel(entry),
      countLabel: countLabel(entry.people, entry.comments),
      countTitle: countTitle(entry.people, entry.comments),
      display: `+${entry.ideaIds.length}\n${countLabel(entry.people, entry.comments)}`,
      hoverTitle: foldedLabel(entry),
      comments: entry.comments,
      folded: entry,
      repliesToDeleted: 0,
    });
  }

  // An edge from a leaf into the idea it is folded under is carried by the
  // folded entry's edge, not drawn separately.
  const foldedInto = new Set<string>();
  for (const entry of payload.folded) {
    if (entry.under === "unconnected") continue;
    for (const ideaId of entry.ideaIds) foldedInto.add(`${ideaId}->${entry.under}`);
  }

  const linking: EdgePayload[] = payload.edges.filter(
    (edge) =>
      !foldedInto.has(`${edge.from}->${edge.to}`) && visibleIds.has(edge.from) && visibleIds.has(edge.to),
  );

  const candidates = mergeReverse(linking);

  for (const entry of payload.folded) {
    if (entry.under === "unconnected" || !visibleIds.has(entry.under)) continue;
    const intoTarget = payload.edges.filter(
      (edge) => edge.to === entry.under && entry.ideaIds.includes(edge.from),
    );
    const byType = sumByType(intoTarget);
    const replyCount = intoTarget.reduce((sum, edge) => sum + edge.replyCount, 0);
    candidates.push({
      id: `${foldedNodeId(entry.under)}->${ideaNodeId(entry.under)}`,
      source: foldedNodeId(entry.under),
      target: ideaNodeId(entry.under),
      type: "folded",
      replyCount,
      byType,
      label: String(replyCount),
    });
  }

  const edges = keepConnected(candidates, minEdgeWeight);
  const hiddenEdgeCount = candidates.length - edges.length;

  return { nodes, edges, hiddenEdgeCount };
}

function ideaNode(idea: IdeaPayload): NodeView {
  return {
    id: ideaNodeId(idea.id),
    kind: "idea",
    label: nodeLabel(idea.label),
    countLabel: countLabel(idea.people, idea.comments),
    countTitle: countTitle(idea.people, idea.comments),
    display: countLabel(idea.people, idea.comments),
    hoverTitle: `${idea.label} (${countTitle(idea.people, idea.comments)})`,
    comments: idea.comments,
    ideaId: idea.id,
    repliesToDeleted: idea.repliesToDeleted,
  };
}

const totalReplies = (edge: EdgeView) => edge.replyCount + (edge.reverseCount ?? 0);

/**
 * Weak edges (fewer than `minEdgeWeight` replies) are hidden only when that
 * leaves the picture as connected as before. A maximum-weight spanning forest
 * (Kruskal: strongest edges first, ties on lowest id) is always kept, so every
 * group of ideas connected in the data stays connected on screen; on top of it
 * every edge at or above the minimum is kept. What gets hidden is only weak,
 * redundant links between ideas already connected another way.
 */
function keepConnected(edges: EdgeView[], minEdgeWeight: number): EdgeView[] {
  const parent = new Map<string, string>();
  const find = (id: string): string => {
    const up = parent.get(id) ?? id;
    if (up === id) return id;
    const root = find(up);
    parent.set(id, root);
    return root;
  };

  const strongestFirst = [...edges].sort((a, b) => totalReplies(b) - totalReplies(a) || a.id.localeCompare(b.id));
  const kept = new Set<string>();

  for (const edge of strongestFirst) {
    const sourceRoot = find(edge.source);
    const targetRoot = find(edge.target);
    if (sourceRoot !== targetRoot) {
      parent.set(sourceRoot, targetRoot);
      kept.add(edge.id);
    } else if (totalReplies(edge) >= minEdgeWeight) {
      kept.add(edge.id);
    }
  }

  return edges.filter((edge) => kept.has(edge.id));
}

// A->B and B->A become one two-headed edge carrying both counts.
function mergeReverse(edges: EdgePayload[]): EdgeView[] {
  const byKey = new Map(edges.map((edge) => [`${edge.from}->${edge.to}`, edge]));
  const views: EdgeView[] = [];
  const consumed = new Set<string>();

  for (const edge of [...edges].sort((a, b) => a.from - b.from || a.to - b.to)) {
    const key = `${edge.from}->${edge.to}`;
    if (consumed.has(key)) continue;
    const reverse = byKey.get(`${edge.to}->${edge.from}`);
    consumed.add(key);

    if (reverse) {
      consumed.add(`${reverse.from}->${reverse.to}`);
      views.push({
        id: `${ideaNodeId(edge.from)}<->${ideaNodeId(edge.to)}`,
        source: ideaNodeId(edge.from),
        target: ideaNodeId(edge.to),
        type: edge.replyCount >= reverse.replyCount ? edge.type : reverse.type,
        replyCount: edge.replyCount,
        reverseCount: reverse.replyCount,
        byType: sumByType([edge, reverse]),
        label: `${edge.replyCount} ⇄ ${reverse.replyCount}`,
      });
    } else {
      views.push({
        id: `${ideaNodeId(edge.from)}->${ideaNodeId(edge.to)}`,
        source: ideaNodeId(edge.from),
        target: ideaNodeId(edge.to),
        type: edge.type,
        replyCount: edge.replyCount,
        byType: { ...edge.byType },
        label: String(edge.replyCount),
      });
    }
  }
  return views;
}

function sumByType(edges: EdgePayload[]): Record<RelationType, number> {
  const totals: Record<RelationType, number> = { rebuts: 0, extends: 0, asks: 0 };
  for (const edge of edges) {
    for (const type of ["rebuts", "extends", "asks"] as RelationType[]) totals[type] += edge.byType[type] ?? 0;
  }
  return totals;
}
