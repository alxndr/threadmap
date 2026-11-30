# ThreadMap

Turns a comment thread URL into an interactive graph of the distinct ideas in it: comments that make the same point are grouped into one node, and edges show how ideas rebut, extend or question each other. Every node links back to the real comments behind it, and every sentence shown is a commenter's own words.

Design documents: the PRD (a Claude doc) for what the product is for and its open questions, and the architecture decision records in [`docs/adr/`](docs/adr/README.md) for how and why it is built this way.

## Running it

Requirements: Elixir 1.17+ and Node 20+ (for the graph's npm packages and its tests).

```sh
mix setup   # also runs npm install in assets/
```

**Try the interface offline** with crude heuristic models (groupings are not meaningful):

```sh
THREADMAP_MODELS=demo mix phx.server
```

**Try it with real Jev but no embedding server** (Jev makes every judgment; crude word-overlap embeddings only shortlist candidates; sends thread text to TypeSafe):

```sh
TYPESAFE_API_KEY=... THREADMAP_MODELS=jev mix phx.server
```

**Run with real models:**

| Variable | Default | What it is |
| --- | --- | --- |
| `TYPESAFE_API_KEY` | none | Jev: matching, and choosing claims, labels and key points (ADR 0007) |
| `JEV_MODEL` | `jev-1.14.0` | pinned because the match threshold is tuned against it |
| `THREADMAP_DAILY_TOKEN_BUDGET` | `25000000` (about $1 a day) | Jev input tokens all visitors may use per UTC day; a run reserves about 6,000 per comment and is refused if that doesn't fit (ADR 0018) |
| `EMBEDDING_BASE_URL`, `EMBEDDING_MODEL` | `http://localhost:8081`, `local` | OpenAI-compatible embeddings server, used only to shortlist candidates |
| `LLM_API_KEY` | none | optional bearer token for the embeddings server |

No generative LLM is used: every claim, label and key point is a commenter's own sentence, chosen by Jev.

```sh
TYPESAFE_API_KEY=... mix phx.server
```

Then open http://localhost:4000 and paste a thread link from Hacker News, Lobsters, Bluesky or any public Discourse forum (one module per site, ADR 0014; Discourse safeguards, ADR 0017).

## Deploying

`main` deploys to Gigalixir's free tier after CI passes (ADR 0010). One-time setup:

1. Create a free Gigalixir app on the **gigalixir-26** stack and note its name.
2. In the GitHub repository's settings, add:
   - secrets `GIGALIXIR_EMAIL`, `GIGALIXIR_API_KEY` (from `gigalixir account:api_key:regenerate` or the Gigalixir dashboard) and `TYPESAFE_API_KEY`
   - the variable `GIGALIXIR_APP_NAME`, and optionally `PHX_HOST` for a custom domain (defaults to `<app>.gigalixirapp.com`)
3. Push to `main`. The deploy job copies the TypeSafe key and the daily token budget into the app's server-side config and pushes the code. The budget is the repository variable `THREADMAP_DAILY_TOKEN_BUDGET` if set, otherwise 25,000,000 tokens (about $1 a day; ADR 0018).

To watch usage and spending, stream the app's logs and keep the usage lines: `gigalixir logs -a <app> | grep usage`. Each run logs a `run.start` line and a `run.finish` line, the second with the comments analyzed and the Jev tokens used. A run refused by the budget logs `run.refused`, and opening a browser's saved copy logs `cache.open` (`ThreadMap.Usage`). The stream shows only new lines; nothing earlier is kept.

To rehearse a production build locally: `MIX_ENV=prod mix assets.deploy && MIX_ENV=prod mix release`.

## Tests

```sh
mix test                      # Elixir: unit, property, contract and LiveView tests; no network
(cd assets && npm test)       # TypeScript view model and browser cache (Vitest)
(cd assets && npm run typecheck)
TYPESAFE_API_KEY=... mix test --only live   # one real call per service; spends a little credit
TYPESAFE_API_KEY=... mix run eval/jev_probe.exs   # live probes of the Jev questions (also eval/*.exs)
```

## Layout

| Path | What lives there |
| --- | --- |
| `lib/thread_map/` | The pipeline, as plain modules with no Phoenix dependency |
| `lib/thread_map/models/` | Model behaviours and adapters (Jev, OpenAI-compatible embeddings, demo) |
| `lib/thread_map_web/live/thread_live.ex` | The single-page flow: input, Confirm, progress; the server keeps nothing after a run (ADR 0009) |
| `assets/ts/graph/` | Graph view model and layout, Cytoscape hook, popups, search and the IndexedDB cache |
| `test/support/` | Outline-based tree factory, StreamData generators, scripted model fakes |
