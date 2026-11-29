# 0015. Reading forum.kglw.net, and no other Discourse forum

- Status: Superseded by 0017 (the one-host restriction; everything else stands)
- Date: 2026-11-28

## Context

forum.kglw.net, the King Gizzard community forum, runs Discourse. Its public JSON gives a topic's first 20 posts plus the IDs of every post. The rest can be fetched by ID (`/t/<id>/posts.json?post_ids[]=...`). Batches of 100 worked, and a 445-post topic loaded in under 4 seconds. `robots.txt` allows `/t/`.

Discourse threads are mostly flat. In that 445-post topic, 147 posts (33%) said which post they answered (`reply_to_post_number`). Only one quoted another post, and it also said which post it answered. Inferring a parent from quotes, which Clod had planned, would have changed nothing there.

## Decision

- Read only `forum.kglw.net`. Supporting any Discourse host would let a visitor's link make the server fetch from any address, so other forums each need adding deliberately.
- The opening post is the topic, playing the part of a story; every later post is a comment. A post's parent is its `reply_to_post_number`, and a reply to the opening post, or a post naming no parent, is top level. Parents are not inferred from quotes.
- A post that answers a post missing from the list (deleted, or hidden from visitors) hangs from a deleted placeholder, as on Hacker News. Staff notices (`post_type` other than 1) are left out, and hidden (flagged) posts count as dead.
- Text comes from the rendered HTML. Quoted posts become `>` lines for the quote marker; link previews become their link; images, embeds and the "username said" header are dropped.
- Remaining posts are fetched 100 at a time, two requests at once.

## Consequences

Forum graphs have many unconnected ideas, because most posts don't say what they answer. This is the open question in the PRD about platforms with little nesting. Adding another Discourse forum means adding its host, with its own platform name.
