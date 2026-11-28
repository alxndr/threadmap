# 0016. Reading Bluesky threads from the public API

- Status: Accepted
- Date: 2026-11-28

## Context

Bluesky's public AppView (`public.api.bsky.app`) answers without a login. `app.bsky.feed.getPostThread` returns a post's whole reply tree in one request, but it stops about 10 levels deep. Asking again from a post cut off there returns its replies. A post's `replyCount` can be higher than the replies returned: replies that are deleted, blocked, or hidden by the thread's author are left out, and asking again does not bring them back. On a post with 791 replies, 522 came back, in about 0.4 seconds.

## Decision

- A thread is identified by `<handle or DID>/<post key>`, as in the post's `bsky.app` link. A handle is resolved to its DID with `com.atproto.identity.resolveHandle` on the same API host. Only that host is ever contacted.
- The linked post plays the part of a story: its text, shortened, is the title. Its replies at every depth are comments, in the order the API returns them.
- Posts that report replies but came back with none are fetched again from that post, four at a time, up to 100 extra requests per thread. Branches cut again are refilled in later rounds.
- "Not found" and "blocked" entries are skipped. Posts labelled `!hide` or `!takedown` count as dead: their text never enters the pipeline.
- Text is the post's plain text, split into paragraphs at blank lines. Bluesky has no inline quote syntax, so nothing is marked as quoted. Quote-posts are embeds, and they are not followed.
- The Confirm step fetches the whole tree to count replies, since `replyCount` counts only direct replies and includes ones that will not be returned. Starting the analysis fetches it again.

## Consequences

Counts match what can actually be analyzed, at the cost of fetching the thread twice. Replies the author hid, and blocked accounts' replies, are absent from the map without notice. A thread reached through a handle and the same thread reached through its DID are cached separately.
