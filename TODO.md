# TODOs

## features

* [x] mobile UX  no good with lots of content in popup
    * the close button now stays in a bar pinned to the top of the sheet; Connections shows the 5 busiest, then "Show all N"
    * [ ] next on phones: a big map fits the screen with circles too small to read; consider starting zoomed in on the busiest group, or a list view (PRD F11)
* [x] make a node grayed-out and/or italics after a user clicks on it to open up the popup
    * [x] link to other-node popups from the Connections list of a node popup
* [x] support more sites
    * [x] lobste.rs
    * [x] forum.kglw.net
    * [x] Bluesky
* [x] allow passing a URL param to specify the URL (to allow for linking to mapped threads, even if the results aren't cached for each user)
* [x] about page
    * [x] linking to [GitHub Sponsors page](https://github.com/sponsors/alxndr)


## bugs

* [x] unusual behavior: the popup shows an entry in both a "rebutted by" listitem *and* an "extended by" entry, "So, it’s probably just christian symbolism., 1 reply" (see most recent screenshot in `~/Desktop/`)
    * not a data bug: two ideas that reply to each other (a rebuttal, then the original author answering back) have an edge each way; the popup now shows both on one line per neighbouring idea
* [x] a comeback to a rebuttal is often classified "extends" where a reader would say "rebuts" (e.g. HN 50619466: silverFork's reply to cogman10); revisit Jev's relation question and re-test it live
    * comebacks (the parent answered the replier's own earlier comment) now get that earlier comment in state and a "rebuts" criterion naming the defence; 33 hand-labelled HN comebacks: 27–28 right before, 29–30 after (`eval/comeback_probe.exs`)


## refactors

* [x] can we trim down the number of requests we make to Jev at all?
    * −12% (3,121 → 2,735 on a 276-comment thread): relation + same-idea in one request, cached pair answers (ADR 0012)
* [ ] probe bundling the claim choice (`propose`) into the reply's request (left for now; worth it mainly if analysis speed matters)
    * gain: ~8% fewer requests (82% of replies match no idea, so need a claim choice), and one round trip per reply instead of two in a row
    * risk: the shared state gains the comment's numbered sentences, which may sway the relation and same-idea answers (the threshold was tuned without them); the claim questions would also see quoted text, and their wording would point at `reply.own_words`
    * cost: the claim choice is asked even for the ~18% of replies that match an idea; only when Jev is both matcher and proposer; comebacks still take two requests
    * test: ~300 real replies asked bundled and unbundled; compare how often relation, matches and chosen sentence change against run-to-run noise (~1,000 requests)
* [ ] decide: real embeddings in jev mode (e.g. a small local model) to tighten shortlists; merge comparisons are ~70% of Jev requests
    * why: jev mode shortlists by word overlap, so real duplicates often rank far down (some at 20–31 of the 8 checked) — merges are likely missed, and the 8-neighbour comparisons can't be trimmed; with meaning-based embeddings, 4 neighbours might do (~35% fewer Jev requests overall; unmeasured)
    * other options considered: a local model on Gigalixir (Ortex + MiniLM: needs a prebuilt binary to install without Rust, memory use unmeasured on the 0.4 GB instance); MiniLM in the reader's browser via Transformers.js (free and most private, but the run then depends on the open tab and the device's speed)
    * [ ] OpenAI option (`text-embedding-3-small`, $0.02 per million tokens: about a tenth of a cent for a 276-comment thread)
        * create an OpenAI API key at platform.openai.com (API keys), and set a monthly budget limit on the account
        * code: in `config/runtime.exs`, have `THREADMAP_MODELS=jev` use `ThreadMap.Models.OpenAICompatible` as the embedder when `EMBEDDING_BASE_URL` is set (it now always uses the word-overlap `Demo` embedder); give embeddings their own `EMBEDDING_API_KEY` instead of sharing `LLM_API_KEY`
        * local run: `EMBEDDING_BASE_URL=https://api.openai.com EMBEDDING_MODEL=text-embedding-3-small EMBEDDING_API_KEY=... TYPESAFE_API_KEY=... THREADMAP_MODELS=jev mix phx.server` (the adapter calls `<base>/v1/embeddings`)
        * measure before switching: on HN 50651117, where the 30 known merges rank with OpenAI embeddings; then one run with `@neighbors 4` in `ThreadMap.Reconcile` — count Jev requests and merges, and check any new merges by eye
        * deploy: add the GitHub secret `OPENAI_API_KEY`; have the deploy job's `gigalixir config:set` also set `EMBEDDING_BASE_URL`, `EMBEDDING_MODEL` and `EMBEDDING_API_KEY`; require them at startup in prod like `TYPESAFE_API_KEY`
        * docs: comment text then also goes to OpenAI — say so on the About page and in the PRD's privacy row, and record the choice in an ADR


## ops

* [ ] decide: scheduled redeploy, so Gigalixir's free tier doesn't scale the app to zero (it does after 30 days without a deploy; warning email at 23 days)
    * plan: weekly `schedule` + `workflow_dispatch` in `ci.yml`; on scheduled runs, redeploy only if the last Gigalixir release is 21+ days old, by pushing an empty commit to Gigalixir only (pushing the same commit again doesn't build)
    * caveat: GitHub turns off scheduled workflows after 60 days without commits (it emails first; re-enabling is one click)
* [ ] move the PRD into this repo
* [ ] explore more funding options
* [x] remove the password gate: a daily Jev token budget (about $1) and a 1,000-comment cap per run instead (ADR 0018, ADR 0019)
    * [ ] if one visitor uses up the day's budget: per-visitor daily limits (by IP, trusting only Gigalixir's forwarded header, IPv6 counted per network block)


## eye candy

* [x] logo / favicon: nodes connected by lines, one root with 3+ leaf nodes
