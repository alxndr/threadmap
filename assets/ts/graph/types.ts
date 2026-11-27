// The payload the server sends after every wave: the only contract between
// the Elixir and TypeScript halves. Built by ThreadMap.Payload.

export type RelationType = "rebuts" | "extends" | "asks";

export interface IdeaPayload {
  id: number;
  label: string;
  people: number;
  comments: number;
  repliesToDeleted: number;
  // false when the idea sits inside a folded entry and is not drawn on its own
  visible: boolean;
}

export interface EdgePayload {
  from: number;
  to: number;
  type: RelationType;
  replyCount: number;
  byType: Record<RelationType, number>;
}

export interface FoldedPayload {
  under: number | "unconnected";
  ideaIds: number[];
  previewIds: number[];
  people: number;
  comments: number;
}

// What the popups show. Sent only with the final payload; the browser keeps it
// and the server keeps nothing after a run (ADR 0009).
export interface CommentDetails {
  author: string | null; // null when the account was deleted
  createdAt: string | null;
  permalink: string;
  text: string; // the author's own words, never text they quoted
}

export interface PanelDetails {
  comments: Record<string, CommentDetails>;
  ideas: Record<string, { memberIds: string[]; keyPoints: { commentId: string; text: string }[] }>;
  replyPairs: Record<string, [string, string][]>; // "from->to" => [[reply, parent], ...]
}

export interface GraphPayload {
  thread: {
    id: string;
    platform: string;
    title: string;
    url: string;
    fetchedAt: string;
    totalComments: number;
    omitted: number;
    failed: number;
  };
  ideas: IdeaPayload[];
  edges: EdgePayload[];
  folded: FoldedPayload[];
  final: boolean; // false while waves are still running
  details?: PanelDetails; // present on the final payload only
}
