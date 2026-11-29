# Architecture Decision Records

Each significant architectural decision gets one short, numbered Markdown file here, so the reasoning survives after the conversation that produced it.

## When to write one

Write an ADR when a choice is hard to reverse, affects more than one module, picks between real alternatives, or departs from the PRD. Small, local choices belong in code comments instead.

## How

1. Copy `template.md` to `NNNN-short-title.md`, using the next number.
2. Fill in Context, Decision and Consequences. Keep it under a page.
3. Add it to the index below in the same commit as the change it describes.
4. Never rewrite an accepted ADR's decision. To change course, write a new ADR and mark the old one `Superseded by NNNN`.

Statuses: `Proposed`, `Accepted`, `Superseded by NNNN`, `Deprecated`.

## Index

| ADR | Title | Status |
| --- | --- | --- |
| [0001](0001-record-architecture-decisions.md) | Record architecture decisions | Accepted |
| [0002](0002-phoenix-without-a-database.md) | One Phoenix app, no server database | Accepted |
| [0003](0003-model-calls-behind-behaviours.md) | Every model call goes behind a behaviour | Accepted |
| [0004](0004-hacker-news-via-firebase.md) | Fetch Hacker News through the Firebase API, not Algolia | Accepted |
| [0005](0005-model-adapters.md) | Model adapters: bundled Jev questions and schema-constrained local LLM | Accepted |
| [0006](0006-graph-rendering.md) | Graph rendering: Cytoscape.js, a pure view model, server-rendered panels | Accepted (layout superseded by 0008, panels by 0009) |
| [0007](0007-live-text-generation.md) | No generative LLM: Jev selects every sentence shown | Accepted |
| [0008](0008-force-directed-layout.md) | Force-directed layout that fills the canvas | Superseded by 0013 (packing and stretching kept) |
| [0009](0009-panel-data-in-the-browser.md) | The browser holds results; the server keeps nothing after a run | Accepted |
| [0010](0010-deploy-to-gigalixir.md) | Deploy to Gigalixir's free tier from GitHub Actions, with the owner's Jev key | Accepted |
| [0011](0011-password-gate.md) | One shared password gates the deployed site | Superseded by 0019 |
| [0012](0012-fewer-jev-requests.md) | Fewer Jev requests: bundle what shares state, cache pair answers | Accepted |
| [0013](0013-radial-tree-layout.md) | Radial tree layout instead of forces | Accepted |
| [0014](0014-thread-sources.md) | One module per site behind a `Source` behaviour | Accepted |
| [0015](0015-kglw-forum.md) | Reading forum.kglw.net, and no other Discourse forum | Superseded by 0017 (host restriction; the rest stands) |
| [0016](0016-bluesky.md) | Reading Bluesky threads from the public API | Accepted |
| [0017](0017-any-discourse-forum.md) | Read any public Discourse forum, with the server's fetches guarded | Accepted |
| [0018](0018-daily-token-budget.md) | A daily Jev token budget, and at most 1,000 comments per run | Accepted |
| [0019](0019-open-site.md) | Open the site: the daily budget replaces the password | Accepted |
