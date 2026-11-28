# 0014. One module per site behind a `Source` behaviour

- Status: Accepted
- Date: 2026-11-28

## Context

ThreadMap read only Hacker News, and HN's module was called directly from the LiveView and the job queue. The next sites are Lobsters, a Discourse forum (forum.kglw.net) and Bluesky. Each has its own API, its own text format and its own way of saying what a comment replies to. The pipeline already works on a site-neutral `Thread` of `Comment`s.

## Decision

- `ThreadMap.Source` is a behaviour: `platform/0`, `name/0`, `example_url/0`, `parse_url/1` (given a parsed URI), `summary/2`, `fetch/2` and `fetch_seconds/1`. Each site gets one module under `ThreadMap.Sources`.
- `ThreadMap.Sources` lists the sources and picks one from a pasted link. Platform names coming from the browser or a shared link (`?site=lobsters&id=...`) are matched against the list, never turned into atoms. A link with no `site` is Hacker News, so existing shared links keep working.
- The LiveView keeps the chosen source and hands its `fetch` to the job queue. The browser cache already keys results by platform.
- Each source fetches only from its own fixed hosts. A visitor's link chooses which thread to read, never which server to contact.
- **Lobsters:** one request to `https://lobste.rs/s/<id>.json` returns every comment with its parent and depth, in the site's ranked order. Text comes from `comment_plain`, the commenter's Markdown, where quotes are `>` lines as the quote marker expects. Links keep their text, and emphasis and code marks are dropped. Deleted and moderated comments become placeholders. A missing story answers 500, not 404, so the source retries once rather than three times.

## Consequences

Adding a site means one module and one line in the registry, plus its test stub config. Error messages name the site. Each new site's text format needs its own converter, because the quote marker reads `>` lines.
