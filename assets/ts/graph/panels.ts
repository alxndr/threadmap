// What each popup shows, built from the payload the browser holds (ADR 0009).
// Pure, so every line a reader sees is unit-tested; popup.ts puts it on screen.

import type { CommentDetails, GraphPayload, IdeaPayload, RelationType } from "./types";
import { breakdownLabel, countLabel, countTitle } from "./view_model";

export interface CommentLink {
  author: string;
  permalink: string;
}

export interface IdeaPanel {
  kind: "idea";
  title: string;
  countsLine: string;
  repliesToDeleted: string | null;
  keyPoints: { text: string; author: string; permalink: string }[];
  keyPointsNote: string | null;
  /** One entry per neighbouring idea, with replies in both directions together. */
  /** Busiest first: most replies in both directions together. */
  connections: { ideaId: number; idea: string; summary: string }[];
  membersTitle: string;
  members: { author: string; time: string; permalink: string; text: string }[];
}

export interface EdgePanel {
  kind: "edge";
  title: string;
  directions: { heading: string; breakdown: string; pairs: { reply: CommentLink; parent: CommentLink }[] }[];
}

export interface FoldedPanel {
  kind: "folded";
  title: string;
  countsLine: string;
  ideas: { id: number; label: string; counts: string }[];
}

export type Panel = IdeaPanel | EdgePanel | FoldedPanel;

// Read after the neighbouring idea's label: "<label> rebutted this idea (2 replies)".
const towardThis: Record<RelationType, string> = {
  rebuts: "rebutted this idea",
  extends: "extended this idea",
  asks: "questioned this idea",
};
const fromThis: Record<RelationType, string> = {
  rebuts: "this idea rebutted it",
  extends: "this idea extended it",
  asks: "this idea questioned it",
};

const plural = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`;
const authorName = (comment: CommentDetails | undefined) => comment?.author ?? "[deleted]";

export function formatTime(iso: string | null): string {
  if (!iso) return "";
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return "";
  return `${date.toISOString().slice(0, 10)} ${date.toISOString().slice(11, 16)} UTC`;
}

function ideaById(payload: GraphPayload, id: number): IdeaPayload | undefined {
  return payload.ideas.find((idea) => idea.id === id);
}

export function ideaPanel(payload: GraphPayload, ideaId: number): IdeaPanel | null {
  const idea = ideaById(payload, ideaId);
  if (!idea) return null;

  const total = payload.thread.totalComments;
  const share = total > 0 ? `, ${Math.round((1000 * idea.comments) / total) / 10}% of the thread` : "";
  const label = (id: number) => ideaById(payload, id)?.label ?? `Idea ${id}`;

  const connections = connectionsOf(payload, ideaId)
    .map(({ neighbourId, incoming, outgoing }, order) => {
      const parts = [
        ...(incoming ? [`${towardThis[incoming.type]} (${plural(incoming.replyCount, "reply", "replies")})`] : []),
        ...(outgoing ? [`${fromThis[outgoing.type]} (${plural(outgoing.replyCount, "reply", "replies")})`] : []),
      ];
      const replies = (incoming?.replyCount ?? 0) + (outgoing?.replyCount ?? 0);
      return { order, replies, connection: { ideaId: neighbourId, idea: label(neighbourId), summary: parts.join(" · ") } };
    })
    // Busiest first, so a long list can show only its top few; ties keep edge order.
    .sort((a, b) => b.replies - a.replies || a.order - b.order)
    .map(({ connection }) => connection);

  const details = payload.details;
  const ideaDetails = details?.ideas[String(ideaId)];
  const comments = details?.comments ?? {};

  const keyPoints = (ideaDetails?.keyPoints ?? []).map((point) => ({
    text: point.text,
    author: authorName(comments[point.commentId]),
    permalink: comments[point.commentId]?.permalink ?? "",
  }));

  const members = (ideaDetails?.memberIds ?? []).map((id) => ({
    author: authorName(comments[id]),
    time: formatTime(comments[id]?.createdAt ?? null),
    permalink: comments[id]?.permalink ?? "",
    text: comments[id]?.text ?? "",
  }));

  const keyPointsNote = !details
    ? "Key points and comments appear when the analysis finishes."
    : keyPoints.length === 0
      ? "No sentence clearly states this idea on its own; see the comments below."
      : null;

  return {
    kind: "idea",
    title: idea.label,
    countsLine: `${countTitle(idea.people, idea.comments)}${share}`,
    repliesToDeleted:
      idea.repliesToDeleted > 0 ? plural(idea.repliesToDeleted, "reply to a deleted comment", "replies to deleted comments") : null,
    keyPoints,
    keyPointsNote,
    connections,
    membersTitle: members.length === 1 ? "The comment" : `All ${members.length} comments`,
    members,
  };
}

/**
 * The ideas joined to `ideaId` by an edge, each once. Two ideas can reply to
 * each other (a comment rebutted, then its author answered back), giving an
 * edge each way; both belong on one line so the exchange reads as one.
 * Ideas that reply to this one come first, in edge order.
 */
function connectionsOf(payload: GraphPayload, ideaId: number) {
  type EdgeOf = GraphPayload["edges"][number];
  const byNeighbour = new Map<number, { neighbourId: number; incoming?: EdgeOf; outgoing?: EdgeOf }>();
  const entry = (neighbourId: number) => {
    if (!byNeighbour.has(neighbourId)) byNeighbour.set(neighbourId, { neighbourId });
    return byNeighbour.get(neighbourId)!;
  };
  for (const edge of payload.edges) if (edge.to === ideaId) entry(edge.from).incoming = edge;
  for (const edge of payload.edges) if (edge.from === ideaId) entry(edge.to).outgoing = edge;
  return [...byNeighbour.values()];
}

export function edgePanel(payload: GraphPayload, from: number, to: number): EdgePanel | null {
  const label = (id: number) => ideaById(payload, id)?.label ?? `Idea ${id}`;
  const comments = payload.details?.comments ?? {};
  const link = (id: string): CommentLink => ({ author: authorName(comments[id]), permalink: comments[id]?.permalink ?? "" });

  const directions = payload.edges
    .filter((edge) => (edge.from === from && edge.to === to) || (edge.from === to && edge.to === from))
    .sort((a, b) => (a.from === from ? -1 : 1) - (b.from === from ? -1 : 1))
    .map((edge) => ({
      heading: `${label(edge.from)} → ${label(edge.to)}`,
      breakdown: breakdownLabel(edge.byType),
      pairs: (payload.details?.replyPairs[`${edge.from}->${edge.to}`] ?? []).map(([reply, parent]) => ({
        reply: link(reply),
        parent: link(parent),
      })),
    }));

  return directions.length === 0 ? null : { kind: "edge", title: "Replies between these ideas", directions };
}

export function foldedPanel(payload: GraphPayload, under: number | "unconnected"): FoldedPanel | null {
  const entry = payload.folded.find((candidate) => String(candidate.under) === String(under));
  if (!entry) return null;

  const title =
    entry.under === "unconnected" ? "Unconnected ideas" : `Responses to ${ideaById(payload, entry.under)?.label ?? "this idea"}`;

  return {
    kind: "folded",
    title,
    countsLine: countTitle(entry.people, entry.comments),
    ideas: entry.ideaIds.map((id) => {
      const idea = ideaById(payload, id);
      return { id, label: idea?.label ?? `Idea ${id}`, counts: idea ? countLabel(idea.people, idea.comments) : "" };
    }),
  };
}

/** Ideas whose label or member comments contain the query (case-insensitive). */
export function searchIdeas(payload: GraphPayload, query: string): number[] {
  const needle = query.trim().toLowerCase();
  if (needle.length < 2) return [];
  const details = payload.details;

  return payload.ideas
    .filter((idea) => {
      if (idea.label.toLowerCase().includes(needle)) return true;
      const memberIds = details?.ideas[String(idea.id)]?.memberIds ?? [];
      return memberIds.some((id) => details?.comments[id]?.text.toLowerCase().includes(needle));
    })
    .map((idea) => idea.id)
    .sort((a, b) => a - b);
}
