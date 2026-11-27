# 0009. The browser holds results; the server keeps nothing after a run

- Status: Accepted
- Date: 2026-11-26

## Context

After each run, `ThreadMap.Jobs` kept the whole thread (every comment's text) and the graph in server memory for an hour, so the detail popups could load members, choose key points with Jev on demand, list an edge's reply pairs, and search comment text. The browser cached only the graph, so a cached result's popups could not show comments. Hosting was being sized for Gigalixir's free tier (0.5 GB, always on), where results piling up for an hour each made memory the constraint. The PRD's risks table already asks to "cache data in browser front-ends, not on a back-end server".

## Decision

- At the end of a run, `ThreadMap.PanelData` builds everything the popups need and it is sent with the final payload under `details`: each idea's member comments (author, time, permalink, the author's own words, never quoted text), verbatim key points chosen by Jev for every idea at the end of the run instead of on demand, and up to 50 reply pairs per edge.
- The server keeps nothing after a run: `Jobs` no longer stores results, the LiveView keeps only the thread header in its state, and `ThreadMap.Details` is removed.
- The browser renders the popups (`assets/ts/graph/panels.ts` for content, `popup.ts` for the DOM, setting all comment text with `textContent`) and runs search over the comments it holds.
- The final payload is cached in IndexedDB under `threadmap:v2:<platform>:<thread id>`, since comment text for a 10,000-comment thread can exceed `localStorage`'s usual 5 MB limit. A cached result is drawn straight from IndexedDB; the server only hears that it was found, plus the thread header. Old `threadmap:v1:` localStorage entries are removed.

## Consequences

Server memory peaks during the one running analysis and returns to idle after it, which fits Gigalixir's free tier. A finished run costs one extra Jev request per idea (key points), paid whether or not a reader opens that popup. The final payload grows with the thread's text (a few MB for the largest threads), sent once over the LiveView socket. Comment text now sits in readers' browsers, so retention was decided on 2026-11-27: a cached result is deleted one week after it was saved, when looked up and in a sweep on every page load. This supersedes ADR 0006's server-rendered panels.
