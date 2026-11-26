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
}
