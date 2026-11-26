# ThreadMap

Turns a comment thread URL into an interactive graph of the distinct ideas in it: comments that make the same point are grouped into one node, and edges show how ideas rebut, extend or question each other. Every node links back to the real comments behind it.

Design documents: the PRD (Claude doc), [`docs/threadmap-implementation-spec.md`](docs/threadmap-implementation-spec.md), and the architecture decision records in [`docs/adr/`](docs/adr/README.md).

## Running it

Requirements: Elixir 1.17+ and Node 20+ (for the graph's npm packages and its tests).

```sh
mix setup   # also runs npm install in assets/
```

**Try the interface offline** with crude heuristic models (groupings are not meaningful):

```sh
THREADMAP_MODELS=demo mix phx.server
```

**Run with real models:**

| Variable | Default | What it is |
| --- | --- | --- |
| `TYPESAFE_API_KEY` | none | Jev, the matcher |
| `JEV_MODEL` | `jev-1.14.0` | pinned because the match threshold is tuned against it |
| `LLM_BASE_URL`, `LLM_MODEL` | `http://localhost:8080`, `local` | OpenAI-compatible chat server for claims, labels, summaries |
| `EMBEDDING_BASE_URL`, `EMBEDDING_MODEL` | `http://localhost:8081`, `local` | OpenAI-compatible embeddings server |
| `LLM_API_KEY` | none | optional bearer token for those servers |

```sh
TYPESAFE_API_KEY=... mix phx.server
```

Then open http://localhost:4000 and paste a Hacker News thread link.

## Tests

```sh
mix test                      # Elixir: unit, property, contract and LiveView tests; no network
(cd assets && npm test)       # TypeScript view model and browser cache (Vitest)
(cd assets && npm run typecheck)
TYPESAFE_API_KEY=... mix test --only live   # one real call per service; spends a little credit
```

## Layout

| Path | What lives there |
| --- | --- |
| `lib/thread_map/` | The pipeline, as plain modules with no Phoenix dependency |
| `lib/thread_map/models/` | Model behaviours and adapters (Jev, OpenAI-compatible, demo) |
| `lib/thread_map_web/live/thread_live.ex` | The single-page flow: input, Confirm, progress, graph, detail panel |
| `assets/ts/graph/` | Graph view model, Cytoscape hook and browser cache |
| `test/support/` | Outline-based tree factory, StreamData generators, scripted model fakes |
