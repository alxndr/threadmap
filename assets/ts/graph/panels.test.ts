import { describe, expect, it } from "vitest";
import { edgePanel, foldedPanel, ideaPanel, searchIdeas } from "./panels";
import type { GraphPayload } from "./types";

const zero = { rebuts: 0, extends: 0, asks: 0 };

const payload: GraphPayload = {
  thread: { id: "1", platform: "hacker_news", title: "T", url: "u", fetchedAt: "2026-11-26T12:00:00Z",
            totalComments: 200, omitted: 0, failed: 0 },
  ideas: [
    { id: 1, label: "Remote work hurts mentoring.", people: 2, comments: 3, repliesToDeleted: 1, visible: true },
    { id: 2, label: "Juniors ramp up faster remotely.", people: 1, comments: 1, repliesToDeleted: 0, visible: true },
    { id: 3, label: "Offices cost too much.", people: 1, comments: 1, repliesToDeleted: 0, visible: false },
  ],
  edges: [
    { from: 2, to: 1, type: "rebuts", replyCount: 4, byType: { ...zero, rebuts: 3, asks: 1 } },
    { from: 1, to: 2, type: "asks", replyCount: 1, byType: { ...zero, asks: 1 } },
  ],
  folded: [{ under: "unconnected", ideaIds: [3], previewIds: [3], people: 1, comments: 1 }],
  final: true,
  details: {
    comments: {
      c1: { author: "alice", createdAt: "2026-11-26T10:05:00Z", permalink: "https://hn/c1", text: "Remote work hurts mentoring. Juniors stall." },
      c2: { author: null, createdAt: null, permalink: "https://hn/c2", text: "Agreed, it does." },
      c3: { author: "alice", createdAt: "2026-11-26T11:00:00Z", permalink: "https://hn/c3", text: "Same point again." },
      c4: { author: "bob", createdAt: "2026-11-26T10:30:00Z", permalink: "https://hn/c4", text: "Our juniors ramped faster with written docs." },
      c5: { author: "carol", createdAt: null, permalink: "https://hn/c5", text: "Rent is brutal." },
    },
    ideas: {
      "1": { memberIds: ["c1", "c2", "c3"], keyPoints: [{ commentId: "c1", text: "Remote work hurts mentoring." }] },
      "2": { memberIds: ["c4"], keyPoints: [] },
      "3": { memberIds: ["c5"], keyPoints: [] },
    },
    replyPairs: { "2->1": [["c4", "c1"]], "1->2": [["c3", "c4"]] },
  },
};

describe("ideaPanel", () => {
  const panel = ideaPanel(payload, 1)!;

  it("titles the popup with the full label and spells out the counts", () => {
    expect(panel.title).toBe("Remote work hurts mentoring.");
    expect(panel.countsLine).toBe("2 people across 3 comments, 1.5% of the thread");
    expect(panel.repliesToDeleted).toBe("1 reply to a deleted comment");
  });

  it("shows key points verbatim with their author and link", () => {
    expect(panel.keyPoints).toEqual([{ text: "Remote work hurts mentoring.", author: "alice", permalink: "https://hn/c1" }]);
  });

  it("lists each neighbouring idea once, with replies in both directions on one line", () => {
    // ideas 1 and 2 reply to each other: 2 rebutted 1, then 1 asked 2 a question
    expect(panel.connections).toEqual([
      {
        ideaId: 2,
        idea: "Juniors ramp up faster remotely.",
        summary: "rebutted this idea (4 replies) · this idea questioned it (1 reply)",
      },
    ]);
  });

  it("lists the busiest connections first", () => {
    const edges = [
      { from: 2, to: 1, type: "rebuts" as const, replyCount: 1, byType: { ...zero, rebuts: 1 } },
      { from: 3, to: 1, type: "extends" as const, replyCount: 5, byType: { ...zero, extends: 5 } },
    ];
    expect(ideaPanel({ ...payload, edges }, 1)!.connections.map((c) => c.ideaId)).toEqual([3, 2]);
  });

  it("lists one-way connections, including weak ones hidden from the graph", () => {
    const oneWay = { ...payload, edges: [payload.edges[0], { from: 3, to: 1, type: "extends" as const, replyCount: 1, byType: { ...zero, extends: 1 } }] };
    expect(ideaPanel(oneWay, 1)!.connections).toEqual([
      { ideaId: 2, idea: "Juniors ramp up faster remotely.", summary: "rebutted this idea (4 replies)" },
      { ideaId: 3, idea: "Offices cost too much.", summary: "extended this idea (1 reply)" },
    ]);
    expect(ideaPanel(oneWay, 2)!.connections).toEqual([
      { ideaId: 1, idea: "Remote work hurts mentoring.", summary: "this idea rebutted it (4 replies)" },
    ]);
  });

  it("lists every member comment, showing deleted accounts as such", () => {
    expect(panel.membersTitle).toBe("All 3 comments");
    expect(panel.members.map((m) => m.author)).toEqual(["alice", "[deleted]", "alice"]);
    expect(panel.members[0].time).toBe("2026-11-26 10:05 UTC");
    expect(panel.members[1].time).toBe("");
  });

  it("explains when no key point was chosen", () => {
    expect(ideaPanel(payload, 2)!.keyPointsNote).toBe("No sentence clearly states this idea on its own; see the comments below.");
    expect(ideaPanel(payload, 2)!.membersTitle).toBe("The comment");
  });

  it("returns null for an unknown idea", () => {
    expect(ideaPanel(payload, 99)).toBeNull();
  });

  it("still opens, without comments, for a payload that has no details yet", () => {
    const partial = ideaPanel({ ...payload, details: undefined, final: false }, 1)!;
    expect(partial.members).toEqual([]);
    expect(partial.keyPointsNote).toBe("Key points and comments appear when the analysis finishes.");
  });
});

describe("edgePanel", () => {
  it("shows both directions with their full breakdown and reply pairs", () => {
    const panel = edgePanel(payload, 2, 1)!;
    expect(panel.title).toBe("Replies between these ideas");
    expect(panel.directions.map((d) => [d.heading, d.breakdown])).toEqual([
      ["Juniors ramp up faster remotely. → Remote work hurts mentoring.", "3 rebut, 1 ask"],
      ["Remote work hurts mentoring. → Juniors ramp up faster remotely.", "1 ask"],
    ]);
    expect(panel.directions[0].pairs).toEqual([
      { reply: { author: "bob", permalink: "https://hn/c4" }, parent: { author: "alice", permalink: "https://hn/c1" } },
    ]);
  });
});

describe("foldedPanel", () => {
  it("lists the folded ideas with their counts", () => {
    const panel = foldedPanel(payload, "unconnected")!;
    expect(panel.title).toBe("Unconnected ideas");
    expect(panel.countsLine).toBe("1 person across 1 comment");
    expect(panel.ideas).toEqual([{ id: 3, label: "Offices cost too much.", counts: "1 / 1" }]);
  });
});

describe("searchIdeas", () => {
  it("matches labels and member comments, ignoring case", () => {
    expect(searchIdeas(payload, "RENT")).toEqual([3]);
    expect(searchIdeas(payload, "juniors")).toEqual([1, 2]);
  });

  it("needs at least two characters", () => {
    expect(searchIdeas(payload, "r")).toEqual([]);
    expect(searchIdeas(payload, "")).toEqual([]);
  });
});
