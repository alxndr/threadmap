import { describe, expect, it } from "vitest";
import type { GraphPayload } from "./types";
import { breakdownLabel, buildView, countTitle, nodeLabel } from "./view_model";

const zero = { rebuts: 0, extends: 0, asks: 0 };

function payload(overrides: Partial<GraphPayload> = {}): GraphPayload {
  return {
    thread: {
      id: "1", platform: "hacker_news", title: "T", url: "u", fetchedAt: "2026-11-26T12:00:00Z",
      totalComments: 100, omitted: 0, failed: 0,
    },
    ideas: [],
    edges: [],
    folded: [],
    final: true,
    ...overrides,
  };
}

const idea = (id: number, people = 1, comments = 1, visible = true) => ({
  id, label: `Idea ${id}`, people, comments, repliesToDeleted: 0, visible,
});

describe("buildView", () => {
  it("shows one node per visible idea", () => {
    const view = buildView(payload({ ideas: [idea(1), idea(2), idea(3, 1, 1, false)] }));
    expect(view.nodes.filter((n) => n.kind === "idea").map((n) => n.ideaId)).toEqual([1, 2]);
  });

  it("labels a folded entry with its size and distinct totals", () => {
    const leaves = [2, 3, 4, 5, 6, 7, 8].map((id) => idea(id, 1, 1, false));
    const view = buildView(payload({
      ideas: [idea(1), ...leaves],
      folded: [{ under: 1, ideaIds: [2, 3, 4, 5, 6, 7, 8], previewIds: [2, 3], people: 30, comments: 41 }],
    }));
    expect(view.nodes.find((n) => n.kind === "folded")?.label).toBe("+7 more responses, 30 / 41");
  });

  it("shows counts as people / comments, expanding to words", () => {
    const view = buildView(payload({ ideas: [idea(1, 12, 19)] }));
    expect(view.nodes[0].countLabel).toBe("12 / 19");
    expect(view.nodes[0].countTitle).toBe("12 people across 19 comments");
    expect(countTitle(1, 1)).toBe("1 person across 1 comment");
  });

  const edge = (from: number, to: number, replyCount: number, type: "rebuts" | "extends" | "asks" = "rebuts") =>
    ({ from, to, type, replyCount, byType: { ...zero, [type]: replyCount } });

  it("never hides an edge whose removal would cut a drawn idea off", () => {
    // A chain 3 -> 2 -> 1 where every edge has 1 reply: all of them are needed.
    const view = buildView(payload({ ideas: [idea(1), idea(2), idea(3)], edges: [edge(2, 1, 1), edge(3, 2, 1)] }));
    expect(view.edges.map((e) => e.id).sort()).toEqual(["idea:2->idea:1", "idea:3->idea:2"]);
    expect(view.hiddenEdgeCount).toBe(0);
  });

  it("keeps a tree connected even when a stronger edge sits below a weak one", () => {
    // 2 and 3 answer 1 weakly; each has a strong responder of its own.
    const view = buildView(payload({
      ideas: [idea(1), idea(2), idea(3), idea(4), idea(5)],
      edges: [edge(2, 1, 1), edge(3, 1, 1), edge(4, 2, 5), edge(5, 3, 5)],
    }));
    expect(view.edges).toHaveLength(4);
    expect(view.hiddenEdgeCount).toBe(0);
  });

  it("hides only weak edges that are redundant, and reports how many", () => {
    // A triangle of 1-reply edges: two keep all three ideas connected, the third is redundant.
    const view = buildView(payload({
      ideas: [idea(1), idea(2), idea(3)],
      edges: [edge(2, 1, 1), edge(3, 1, 1), edge(3, 2, 1)],
    }));
    expect(view.edges).toHaveLength(2);
    expect(view.hiddenEdgeCount).toBe(1);
  });

  it("keeps every edge at or above the minimum weight, redundant or not", () => {
    const view = buildView(payload({
      ideas: [idea(1), idea(2), idea(3)],
      edges: [edge(2, 1, 3), edge(3, 1, 3), edge(3, 2, 2)],
    }));
    expect(view.edges).toHaveLength(3);
    expect(buildView(payload({
      ideas: [idea(1), idea(2), idea(3)],
      edges: [edge(2, 1, 3), edge(3, 1, 3), edge(3, 2, 1)],
    }), 1).edges).toHaveLength(3);
  });

  it("prefers the strongest links when choosing which redundant edge to hide", () => {
    const view = buildView(payload({
      ideas: [idea(1), idea(2), idea(3)],
      edges: [edge(2, 1, 1), edge(3, 1, 1), edge(3, 2, 1, "asks")],
    }), 5);
    // all weak; ties break on the lowest ids, so 2->1 and 3->1 stay
    expect(view.edges.map((e) => e.id).sort()).toEqual(["idea:2->idea:1", "idea:3->idea:1"]);
  });

  it("draws A->B and B->A as one two-headed edge with both counts", () => {
    const view = buildView(payload({
      ideas: [idea(1), idea(2)],
      edges: [
        { from: 1, to: 2, type: "rebuts", replyCount: 4, byType: { ...zero, rebuts: 4 } },
        { from: 2, to: 1, type: "asks", replyCount: 3, byType: { ...zero, asks: 3 } },
      ],
    }));
    expect(view.edges).toHaveLength(1);
    expect(view.edges[0]).toMatchObject({ replyCount: 4, reverseCount: 3, label: "4 ⇄ 3", type: "rebuts" });
    expect(breakdownLabel(view.edges[0].byType)).toBe("4 rebut, 3 ask");
  });

  it("routes folded leaves' edges through the folded entry", () => {
    const view = buildView(payload({
      ideas: [idea(1), idea(2, 1, 1, false), idea(3, 1, 1, false)],
      edges: [
        { from: 2, to: 1, type: "rebuts", replyCount: 2, byType: { ...zero, rebuts: 2 } },
        { from: 3, to: 1, type: "extends", replyCount: 3, byType: { ...zero, extends: 3 } },
      ],
      folded: [{ under: 1, ideaIds: [2, 3], previewIds: [2, 3], people: 2, comments: 5 }],
    }));
    expect(view.edges).toEqual([
      expect.objectContaining({ source: "folded:1", target: "idea:1", type: "folded", replyCount: 5 }),
    ]);
  });

  it("labels the unconnected entry", () => {
    const view = buildView(payload({
      ideas: [idea(1, 1, 1, false), idea(2, 2, 3, false)],
      folded: [{ under: "unconnected", ideaIds: [2, 1], previewIds: [2, 1], people: 3, comments: 4 }],
    }));
    expect(view.nodes.map((n) => n.label)).toEqual(["Unconnected ideas (2), 3 / 4"]);
  });
});

describe("breakdownLabel", () => {
  it("lists every relation type present", () => {
    expect(breakdownLabel({ rebuts: 4, extends: 0, asks: 3 })).toBe("4 rebut, 3 ask");
    expect(breakdownLabel({ rebuts: 0, extends: 2, asks: 0 })).toBe("2 extend");
  });
});

describe("circle text", () => {
  it("an idea's circle shows only people / comments, with its label on hover", () => {
    const view = buildView(payload({ ideas: [idea(1, 12, 19)] }));
    expect(view.nodes[0].display).toBe("12 / 19");
    expect(view.nodes[0].hoverTitle).toBe("Idea 1 (12 people across 19 comments)");
  });

  it("a folded entry's circle shows how many ideas it holds and its totals", () => {
    const view = buildView(payload({
      ideas: [idea(1), idea(2, 1, 1, false), idea(3, 1, 1, false)],
      folded: [{ under: 1, ideaIds: [2, 3], previewIds: [2, 3], people: 2, comments: 5 }],
    }));
    const folded = view.nodes.find((n) => n.kind === "folded")!;
    expect(folded.display).toBe("+2\n2 / 5");
    expect(folded.hoverTitle).toBe("+2 more responses, 2 / 5");
  });
});

describe("nodeLabel", () => {
  it("keeps short labels whole", () => {
    expect(nodeLabel("Remote work hurts mentoring.")).toBe("Remote work hurts mentoring.");
  });

  it("shortens long sentences at a word boundary", () => {
    const long = "Juniors stall without someone nearby to ask quick questions, and seniors never notice because they are heads-down all day.";
    const short = nodeLabel(long);
    expect(short.length).toBeLessThanOrEqual(90);
    expect(short.endsWith("…")).toBe(true);
    expect(long.startsWith(short.slice(0, -1))).toBe(true);
    expect(short).not.toMatch(/ …$/);
  });
});
