# TODOs

## features

* [ ] log usage & spend-of-budget


## bugs

* ...


## refactors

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


## eye candy

* ...
