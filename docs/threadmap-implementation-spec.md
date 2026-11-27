# Implementation spec and test plan

This spec turns the ThreadMap PRD's pipeline into modules an engineer or coding agent can build test-first, deterministic core first, with every model call behind a behaviour that tests replace with a fake.

## Approach

Build the deterministic core first, test-first, so every pipeline rule in the PRD is pinned by a failing test before code exists; model quality is measured separately on the golden set, never in unit tests.

| Layer | What it covers | How it is tested |
| --- | --- | --- |
| Deterministic core | Normalizing, pruning, selection, quote marking, wave planning, union-find merges, edges, counts, folding, excerpt verification | ExUnit example tests plus StreamData property tests; no network |
| Orchestration | The wave loop, reconciliation, cleanup, retries, concurrency caps | ExUnit with Mox fakes for every model behaviour; fakes return scripted scores and texts |
| Adapters | HN fetch, Jev and embedding HTTP clients | Contract tests against recorded responses (Req test adapter); one opt-in live smoke test each, tagged `:live` and excluded by default |
| Model quality | Whether matching, claims, labels and key points are right | Golden-set evaluation runs, outside the unit suite (overnight on the 2018 Mac mini) |
| Browser | Graph rendering and folding display | TypeScript tests (Vitest) against fixed JSON payloads |

**Build order.** Each step starts with its tests: (1) data structs, (2) HN normalizer, (3) pruning, (4) breadth-first selection, (5) quote marking, (6) wave planning, (7) per-comment matching with fakes, (8) wave reconciliation, (9) cleanup merges, (10) edges, (11) counts, (12) folding, (13) key point selection and verification, (14) the orchestrator with concurrency and retries, (15) LiveView progress, (16) the TypeScript graph view.

**Determinism rule.** Every function that iterates over comments or ideas sorts by a stable key first (comment ID, then idea ID), so the same inputs and fake outputs always produce the same graph. Tests rely on this.

## Project layout

One Phoenix application, `thread_map`, with the pipeline as plain modules that know nothing about Phoenix, so they can be tested in isolation.

| Module | Responsibility |
| --- | --- |
| `ThreadMap.Types` | Structs shared by every stage (see Data model) |
| `ThreadMap.Sources.HackerNews` | Crawl a thread through the HN Firebase API (ADR 0004) and normalize it to a `Thread` |
| `ThreadMap.Tree` | Pruning deleted and dead leaves, breadth-first selection, depth and parent lookups |
| `ThreadMap.Quotes` | Splitting each comment into its author's own words and quoted spans |
| `ThreadMap.Waves` | Planning waves by depth and chunking them |
| `ThreadMap.Matching` | Per-comment classify, shortlist, score, attach or propose; resolving bare replies after each wave |
| `ThreadMap.Reconcile` | Merging duplicate new ideas within a wave, and the final cleanup merge |
| `ThreadMap.Edges` | Building typed, weighted edges from reply structure |
| `ThreadMap.Counts` | People and comment counts per idea |
| `ThreadMap.Fold` | Leaf folding and the unconnected-ideas entry |
| `ThreadMap.Excerpts` | Choosing key points from authors' own words and verifying them verbatim |
| `ThreadMap.Pipeline` | Orchestrating the stages, concurrency caps, retries and progress events |
| `ThreadMap.Models.*` | Behaviours (`Embedder`, `Matcher`, `Proposer`, `Summarizer`) and their HTTP adapters (`Jev`, `OpenAICompatible`) |
| `ThreadMapWeb.ThreadLive` | URL input, Confirm step, progress, and pushing graph updates |
| `assets/ts/graph/` | TypeScript: graph rendering, layout, folded entries, detail panel, browser cache |

Adapters are chosen by configuration (`config :thread_map, :matcher, ThreadMap.Models.Jev`), so tests set the Mox fakes and the prototype can swap models without code changes.

## Data model

Six structs carry the whole pipeline; each stage returns new structs rather than mutating shared state, which keeps stages testable on their own.

```elixir
defmodule ThreadMap.Types.Comment do
  @enforce_keys [:id, :depth]
  defstruct [
    :id,              # platform comment ID, string
    :parent_id,       # nil for top-level comments
    :author,          # nil when deleted
    :created_at,      # DateTime
    :text,            # plain text, HTML removed
    :permalink,       # URL of the comment on its platform
    :depth,           # 1 = top-level
    status: :live,    # :live | :deleted | :dead
    own_text: nil,    # set by ThreadMap.Quotes: the author's own words only
    quotes: []        # [%{text: String.t(), source: :parent | :external}]
  ]
end

defmodule ThreadMap.Types.Thread do
  defstruct [
    :id, :title, :url, :platform, :fetched_at,
    comments: %{},    # %{comment_id => Comment}
    children: %{},    # %{comment_id | :root => [comment_id]} in the platform's ranked order
    total_count: 0,   # comments on the platform, before pruning or selection
    omitted: 0        # comments left out by selection
  ]
end

defmodule ThreadMap.Types.Idea do
  defstruct [
    :id,              # integer, assigned in creation order; stable within a run
    :claim,           # one-sentence claim, used as the label until cleanup
    :label,           # a member's sentence chosen by Jev at cleanup (ADR 0007)
    :embedding,       # list of floats, from the Embedder
    :created_in_wave,
    comment_ids: MapSet.new()
  ]
end

defmodule ThreadMap.Types.Assignment do
  # One per comment: which ideas it joined and how it relates to its parent
  defstruct [:comment_id, :relation, idea_ids: []]
  # relation: :top_level | :rebuts | :supports | :extends | :asks | :parent_unknown
end

defmodule ThreadMap.Types.Edge do
  defstruct [
    :from, :to,       # idea IDs; from responds to to
    :type,            # majority of by_type; ties go rebuts, then extends, then asks
    reply_count: 0,
    by_type: %{rebuts: 0, extends: 0, asks: 0},
    reply_pairs: []   # [{reply_comment_id, parent_comment_id}]
  ]
end

defmodule ThreadMap.Types.FoldedEntry do
  defstruct [
    :under,           # idea ID it folds beneath, or :unconnected
    idea_ids: [],     # sorted by people, descending
    preview_ids: [],  # first 2 of idea_ids (placeholder count)
    people: 0, comments: 0
  ]
end
```

A `Graph` result bundles `ideas`, `assignments`, `edges`, per-idea `counts` (`%{people: n, comments: n}`), `folded` entries, and `replies_to_deleted` (per-idea counts of replies whose parent was a deleted placeholder).

## Model behaviours

Every model call goes through one of four behaviours, so the pipeline never knows which vendor or model answered, and tests swap in fakes with no network.

```elixir
defmodule ThreadMap.Models.Context do
  # What a model sees about one comment; comment text is always passed as data, never as instructions
  defstruct [:own_text, :parent_text, :title, quotes: []]
end

defmodule ThreadMap.Models.Embedder do
  @callback embed([String.t()]) :: {:ok, [[float()]]} | {:error, term()}
end

defmodule ThreadMap.Models.Matcher do
  alias ThreadMap.Models.Context
  # Relation of a reply to its parent, as probabilities that sum to about 1
  @callback classify_relation(Context.t()) ::
              {:ok, %{rebuts: float(), supports: float(), extends: float(), asks: float()}} | {:error, term()}
  # Does this comment express the same claim with the same position as this idea? 0.0 to 1.0
  @callback same_idea(Context.t(), claim :: String.t()) :: {:ok, float()} | {:error, term()}
  # The same question for two ideas, used in reconciliation and cleanup
  @callback same_claim(String.t(), String.t()) :: {:ok, float()} | {:error, term()}
end

defmodule ThreadMap.Models.Proposer do
  alias ThreadMap.Models.Context
  # One or more one-sentence claims, or :no_substance for a comment with nothing to propose
  @callback propose(Context.t()) :: {:ok, [String.t()]} | {:ok, :no_substance} | {:error, term()}
end

defmodule ThreadMap.Models.Summarizer do
  # Labels only; there is no written summary (ADR 0007)
  @callback label(member_texts :: [String.t()]) :: {:ok, String.t()} | {:error, term()}
end
```

**Fakes.** `test/test_helper.exs` defines a Mox mock per behaviour for precise single-call tests. Orchestrator tests use `ThreadMap.Fakes.Scripted`, which answers from a lookup table keyed by comment ID and claim (for example, comment `c7` against claim `"remote work hurts mentoring"` scores 0.91), so a whole thread runs deterministically. A missing table entry raises, which catches calls the test did not expect.

**Adapter rules.** Adapters validate every model output against its type before returning it: a score outside 0 to 1, an empty claim, a choice outside the offered sentences, or an LLM-written claim longer than 40 words (placeholder) becomes `{:error, :invalid_output}`. This is the main defense against comments that try to steer the model.

## Ingestion, pruning, selection and quotes

These four stages are pure functions over a `Thread`, so they get the densest tests: every rule below is one test case.

### `Sources.HackerNews.normalize(story, items) :: Thread.t()`

1. Converts the nested `children` tree into `comments` and `children` maps, with `depth` 1 for top-level comments.
2. Converts comment HTML to plain text: `<p>` becomes a paragraph break, entities are decoded (`&gt;` to `>`), `<i>` is kept as an italic marker for quote detection, links keep their URL text.
3. Sets `permalink` to `https://news.ycombinator.com/item?id=<id>`.
4. Marks comments `:deleted` or `:dead` from Firebase's explicit `deleted` and `dead` flags, and never carries a dead comment's text into the pipeline. Confirmed against the record thread: Algolia omits both kinds, together with every reply beneath them, which is why it is not used (ADR 0004).
5. Orders each comment's children in HN's ranked order (Firebase `kids` order); if that order is unavailable, by `created_at`.
6. Never fails on a missing score: HN often returns `null` points.

### `Tree.prune(thread) :: Thread.t()`

1. Removes a deleted leaf.
2. Keeps a deleted comment that has a live reply, as a blank placeholder.
3. Removes a chain of deleted comments with no live comment beneath them, repeating until no blank leaf remains.
4. Treats a dead comment exactly like a deleted one, even when its text is present.
5. Removes a live leaf whose text is empty or whitespace only.
6. Property: no leaf in the result is deleted, dead or empty, and every live non-empty comment in the input survives.

### `Tree.select(thread, budget) :: Thread.t()`

1. Returns the thread unchanged, with `omitted: 0`, when it has `budget` or fewer live comments.
2. Otherwise takes comments breadth-first: all of depth 1 in ranked order, then depth 2, and so on, until `budget` live comments are taken. Placeholders needed as ancestors are kept and do not count toward the budget.
3. Sets `omitted` to the number of live comments left out.
4. Property: every kept comment's parent is kept or is the post itself.
5. Property: no comment at depth d + 1 is kept while a comment at depth d is left out.

### `Quotes.mark(comment, parent) :: Comment.t()`

1. A paragraph starting with `>` is a quote; the rest of the comment is `own_text`.
2. A quote that closely matches the parent's text gets `source: :parent`; any other quote gets `source: :external`. Close match: at least 0.8 (placeholder) of the quote's normalized words appear in order in the parent.
3. An entirely italic paragraph is a quote only if it closely matches the parent; otherwise it stays in `own_text` as emphasis.
4. Italics inside a sentence never count as a quote.
5. A comment that is only quotes ends with an empty `own_text`; how such a comment is matched is listed under Defaults.
6. Property: `own_text` plus all quote texts, with whitespace normalized, reproduce the comment's text with nothing added.

## Waves, matching, reconciliation and cleanup

These stages call models, so their tests run against fakes and check decisions and call patterns, not model quality.

### `Waves.plan(thread, chunk_size \\ 250) :: [[comment_id]]`

1. One wave per depth, shallowest first; comments within a wave in ranked, breadth-first order.
2. A depth with more than `chunk_size` comments splits into consecutive chunks, each its own wave.
3. Blank placeholders never appear in a wave.

### `Matching.match(comment, context, snapshot, models) :: {Assignment.t(), [claim]}`

`snapshot` is the idea list as it stood when the wave started. Rules apply in this order:

1. A top-level comment gets relation `:top_level` and skips classification.
2. A reply to a blank placeholder gets relation `:parent_unknown`, skips classification, and has no parent ideas to include.
3. Any other reply is classified; its relation is the highest-probability label, with ties broken rebuts, extends, asks, supports.
4. A `:supports` reply is scored only against its parent's ideas and joins every one scoring 0.67 or more. If none does, it continues to step 5.
5. Shortlist: embed `own_text`, take the 8 (placeholder, range 5 to 10) nearest ideas in the snapshot by cosine similarity, and add the parent's ideas if missing.
6. Score each shortlisted idea with `same_idea`; attach the comment to every idea scoring 0.67 or more. The threshold is inclusive.
7. If nothing reaches 0.67, call `Proposer.propose`; the returned claims become candidates for reconciliation.

Test cases:

1. A top-level comment scoring 0.91 on an existing idea attaches to it and never calls `classify_relation` or `propose`.
2. A supporting reply that scores 0.8 on its parent's idea joins it without any embedding or shortlist call.
3. A supporting reply that scores 0.5 on its parent's ideas falls through to the shortlist.
4. A comment scoring 0.7 and 0.9 on two ideas attaches to both.
5. A score of exactly 0.67 attaches; 0.669 leads to a proposal.
6. The parent's ideas are scored even when the embedding ranks them last.
7. Ideas proposed earlier in the same wave are never candidates.
8. A reply to a placeholder never calls `classify_relation`.
9. A proposer answer of `:no_substance` is resolved after the wave, not in this step (see `Matching.resolve_bare_replies`).

### `Matching.resolve_bare_replies(wave, thread, assignments)`

Runs after each wave's reconciliation, so the new ideas of a reply's siblings (other replies to the same comment) already exist. It handles every reply in the wave whose proposer answer was `:no_substance`:

1. **Pure agreement** (relation `:supports`): joins every idea of the comment it replies to, raising their counts. No edge.
2. **Pure negation** (relation `:rebuts`), with a sibling that rebuts the same comment with substance: joins the ideas of the highest-ranked such sibling.
3. **Pure negation with no such sibling:** all bare negations of that comment form one new idea, with the claim "Disagrees: <the parent's first idea>", and each adds a rebuts edge to each of the parent's ideas.
4. Anything else with no substance ("lol"), a bare negation of a deleted comment, and a bare top-level comment join no idea.

Test cases:

1. "Exactly." under comment C joins C's idea; C's idea gains 1 comment and no edge appears.
2. "No." under C, with sibling "No, because the data says otherwise" in idea N, joins N.
3. "No." alone under C becomes a new idea that rebuts C's idea.
4. Two "Wrong." replies under C, and nothing else, form one new idea with 2 comments.
5. "No." under C with two substantive rebutting siblings joins the ideas of the higher-ranked one.
6. "lol" under C joins no idea.

### `Reconcile.wave(candidates, models) :: [Idea.t()]`

1. Each candidate claim is compared with `same_claim` against its 8 nearest other candidates by embedding, not against all of them, to keep calls roughly linear.
2. Pairs scoring 0.67 or more merge, transitively (union-find).
3. A merged idea keeps the claim of its earliest comment in ranked order; IDs are assigned in that same order.
4. Test: candidates A~B and B~C merge into one idea even though A and C were never compared. This is intended, and cleanup labels the result from all its comments.
5. Property: every candidate's comment belongs to at least one new idea.

### `Reconcile.cleanup(ideas, assignments, models)`

1. Compares each idea with its 8 nearest ideas by embedding and merges pairs scoring 0.67 or more, keeping the lowest ID and uniting comment sets.
2. Rewrites every assignment that pointed at a merged-away idea.
3. Calls `Summarizer.label` once per surviving idea with up to 30 (placeholder) member texts, chosen nearest the idea's centroid.
4. If labeling fails, the idea keeps its claim as its label; the run does not fail.
5. Writes no summary; the panel's key points are chosen on demand by `Excerpts.pick`.

## Edges, counts, folding and excerpts

These stages are deterministic again and encode most of the product decisions made in the PRD, so each decision has a named test.

### `Edges.build(thread, assignments) :: [Edge.t()]`

1. A reply with relation `:rebuts`, `:extends` or `:asks` adds one reply to the edge from each of its ideas to each of its parent's ideas.
2. Test (multi-idea rule): a reply in ideas {A, B} answering a parent in {C, D} produces four edges, A→C, A→D, B→C and B→D, each with `reply_count` 1.
3. When a reply and its parent share an idea, that pair adds no edge; it counts as a reply within the idea.
4. `:supports`, `:top_level` and `:parent_unknown` comments add no edges. Each `:parent_unknown` reply adds 1 to `replies_to_deleted` for each of its ideas.
5. `type` is the most common relation in `by_type`; ties go rebuts, then extends, then asks.
6. A→B and B→A stay two separate edges; drawing them as one two-headed edge is the browser's job.
7. No weight threshold is applied here; hiding weak edges is a display setting.

### `Counts.compute(ideas, thread)`

1. `comments` is the number of member comments; `people` is the number of distinct non-missing authors among them.
2. Test: one author with 8 comments in an idea counts as 1 person and 8 comments.
3. A comment by a deleted author counts toward comments, not people.
4. A comment in two ideas counts in both.

### `Fold.fold(ideas, edges, counts) :: [FoldedEntry.t()]`

1. A leaf idea is one with no incoming edges, counting every edge, including weak ones.
2. For each idea X, the leaf ideas with an edge to X are its leaf children. Two or more fold into one entry under X; exactly one stays visible.
3. A leaf child with edges to several ideas is listed in the folded entry of each of them that folds. It is also drawn as its own node if it is the only leaf child of any of them.
4. Ideas with no edges at all fold into one `:unconnected` entry when there are two or more.
5. Each entry sorts its ideas by people, then comments, both descending, then by ID; `preview_ids` are the first 2.
6. Entry totals count distinct people and distinct comments across its ideas, not sums, so a person in two folded ideas counts once.
7. Test (no cascade): in A ← B ← C ← D with two extra leaves under C, folding hides the leaves under C, and B and C stay visible even though C's only children are now folded.

### `Excerpts.pick(idea, thread, models, max \\ 3)`

1. Candidates come only from authors' `own_text`, split into sentences; quoted spans are never candidates.
2. Shortlists the 20 (placeholder) sentences nearest the idea's centroid; when the matcher can rank key points (Jev), keeps only those judged at 0.5 (placeholder) or more to make the idea's point; then picks up to 3 (placeholder), preferring different authors. These key points stand in for a written summary (ADR 0007).
3. Keeps an excerpt only if, after whitespace normalization, it appears exactly in its comment's `own_text`; otherwise drops it.
4. Test: a quoted line closest to the centroid is still never picked.
5. Test: an excerpt altered by one character fails the verbatim check and is dropped.

## Concurrency, progress and the browser contract

Each analysis runs as one supervised job that streams a graph payload to the browser after every wave; the payload type below is the only contract between the Elixir and TypeScript halves.

### `Pipeline.run(url, opts)`

1. Runs as a task under a `Task.Supervisor`, one per analysis, so a crash in one job never affects another.
2. Caps concurrent calls per model with `Task.async_stream(max_concurrency: n, ordered: true)`: Jev 16 (shared by all its roles), embedder 8 (all placeholders, tuned during the prototype).
3. Retries a failed model call twice with backoff (250 ms, then 1 s; placeholders). A comment whose calls still fail is left out of every idea and listed in the result's `failed` count; the run continues.
4. Broadcasts on `Phoenix.PubSub` topic `job:<id>`: `{:fetched, count}`, `{:wave_done, index, payload}`, `{:cleanup_done, payload}` and `{:failed, reason}`.
5. Runs one job at a time on the inference machine and queues the rest, reporting queue position (see Defaults).
6. Test: with a fake that fails once and then succeeds, the comment is matched normally; with a fake that always fails, the comment is counted in `failed` and every other comment still lands.
7. Test: a thread with three depth levels produces three `:wave_done` events, in order, then one `:cleanup_done`.

### Browser payload

```typescript
type RelationType = "rebuts" | "extends" | "asks";

interface GraphPayload {
  thread: { title: string; url: string; fetchedAt: string; totalComments: number; omitted: number; failed: number };
  ideas: { id: number; label: string; people: number; comments: number; repliesToDeleted: number }[];
  edges: { from: number; to: number; type: RelationType; replyCount: number;
           byType: Record<RelationType, number> }[];
  folded: { under: number | "unconnected"; ideaIds: number[]; previewIds: number[];
            people: number; comments: number }[];
  final: boolean;   // false while waves are still running
}
```

The final payload also carries `details`: each idea's member comments (author, time, permalink, the author's own words), verified key points chosen at the end of the run, and up to 50 reply pairs per edge. The browser renders the popups and runs search from it, and the server keeps nothing after a run (ADR 0009). There is no written summary (ADR 0007).

**Browser cache.** The final payload, comments included, is stored in IndexedDB (a big thread's text can pass `localStorage`'s usual 5 MB limit) under `threadmap:v2:<platform>:<thread id>` with its fetch and save times; every access fails soft because storage can be unavailable. A cached result skips the Confirm step, is drawn without contacting the server, and shows a refresh option. Results are deleted one week after they were saved (decided 2026-11-27).

**Browser tests (Vitest).** Given fixed payloads: the graph shows one node per visible idea; a folded entry reads "+7 more responses, 30 / 41"; a node's count reads "12 / 19" and expands to "12 people across 19 comments"; an edge's panel lists its full type breakdown.

## Fixtures and property tests

Tests draw on three kinds of input: small hand-written trees for exact cases, recorded HN threads for realistic shapes, and generated trees for properties that must hold everywhere.

**Hand-written trees.** A test helper builds a `Thread` from an indented outline, so a case reads like the thread it models:

```elixir
thread = Factory.tree("""
c1 alice: Remote work hurts mentoring.
  c2 [deleted]
    c3 bob: Our juniors ramped faster remotely.
  c4 carol: > Remote work hurts mentoring.
            Only without written docs.
c5 [dead] spam
""")
```

**Recorded HN threads.** A mix task, `mix thread_map.record_fixture <item_id>`, saves the Firebase items under `test/fixtures/hn/`: one small thread (about 50 comments), one of about 500, and the 9,274-comment record thread (compressed), the last used only for selection and wave-planning tests. HN comments belong to their authors, so fixtures stay in a private repository.

**Scripted fake tables.** Orchestrator scenarios keep their model answers in `test/fixtures/scripts/*.exs`, one table per scenario, next to the tree they script.

**Property tests (StreamData).** A generator produces random comment trees (depth up to 8, up to 5 replies per comment, random deleted, dead and empty comments) and random idea assignments. Properties:

1. Pruning leaves no blank leaf and keeps every live, non-empty comment.
2. Selection keeps every kept comment's parent, takes depths in order, and never exceeds the budget of live comments.
3. Quote marking loses and adds no text.
4. Wave planning includes every non-placeholder comment exactly once, with depths never decreasing.
5. Every edge's reply pairs are real reply-parent pairs, no edge runs from an idea to itself, and supporting replies never create edges.
6. Folding leaves every idea visible or inside at least one folded entry, lists a leaf idea at most once per idea it responds to, and never hides an idea that has incoming edges.
7. People never exceed comments for any idea or folded entry.
8. Determinism: running the whole pipeline twice with the same scripted fakes yields byte-identical payloads.

**Golden set.** Model-quality evaluation lives in `mix thread_map.eval`, outside `mix test`, and writes a report of placement accuracy, duplicate nodes and key point fit per model.

## Defaults that need confirmation

Writing the spec surfaced eleven cases the PRD does not decide; each default below is Claude's choice, written into a test so it is easy to find and change. Three have since been decided and are marked.

| Case | Default in this spec | Alternative |
| --- | --- | --- |
| A reply that is only quotes, with no words of its own | Joins its parent's ideas as support, like "+1" | Treat it as a blank placeholder, so its replies get no edges |
| Proposer finds nothing substantive in a reply | Decided: pure agreement joins the replied-to comment's ideas; pure negation joins a rebutting sibling's idea, or forms one new idea; anything else joins no idea | (decided) |
| Proposer finds nothing substantive in a top-level comment | Joins no idea and is counted nowhere | Count it in a visible "Other comments" total |
| A leaf idea that responds to several ideas | Decided: listed in every folded entry it qualifies for | (decided) |
| Exactly one unconnected idea | Stays visible | Always fold unconnected ideas |
| Relation ties in classification | Rebuts, then extends, then asks, then supports | Treat a tie as "extends" |
| Duplicate claims within a wave | Merge transitively (A~B and B~C make one idea) | Merge only pairs that match directly |
| A comment whose model calls keep failing | Left out of every idea and counted as failed; the run continues | Fail the whole run |
| Several analyses at once on one inference machine | One runs, the rest queue with a visible position | Run them interleaved, each slower |
| HN reply order | Firebase `kids` order, decided (ADR 0004): Algolia's time order is not used | Time posted only |
| Excerpts for an idea | Prefer different authors | Pure nearness to the idea's center |

New numeric placeholders introduced here: shortlist and neighbor size 8, chunk size 250, up to 30 texts per label, claims capped at 40 words, concurrency caps of 16 and 8, a 0.5 key point threshold from a 20-sentence shortlist, and retry delays of 250 ms and 1 s. Like the PRD's placeholders, each is a starting value for the prototype to tune.

## Implementation notes

The build (repository `threadmap`, 2026-11-26) follows this spec, with these departures; each is recorded in code or in an ADR under `docs/adr/`.

| Area | Spec | As built | Why |
| --- | --- | --- | --- |
| HN source | Algolia items endpoint | Firebase crawl, 32 requests at a time | Algolia drops deleted and dead comments with their replies (ADR 0004) |
| `Comment` | `text` only | also `paragraphs`, each flagged if entirely italic | quote detection needs italics; `text` carries no markup |
| `Matching.match` | returns `{Assignment, [claim]}` | returns a `Result` with assignment, proposal and the comment's embedding | cleanup picks label texts near each idea's centre |
| Scoring | one `same_idea` call per pair | `same_idea_many/2` when the adapter exports it: one Jev request per comment | TypeSafe bundles questions that share state (ADR 0005) |
| Supports fall-through | rescore parent ideas in the shortlist | reuse the scores from the supports step | avoids asking the same question twice |
| Concurrency caps | `Task.async_stream` per model | a semaphore per model service, shared by all jobs | caps hold across comments and jobs |
| Payload | ideas without visibility | each idea carries `visible` | a leaf can be folded under one idea and drawn as another's only child |
| Claims, labels, summaries | written by a local LLM; summaries streamed | chosen verbatim by Jev; key points replace summaries | one model service, and nothing shown can misquote a commenter (ADR 0007) |
| Queue | inside `Pipeline` | `ThreadMap.Jobs` | separates the one-at-a-time queue from the wave loop |
| Detail panel | loaded from the server on demand | sent with the final payload (`ThreadMap.PanelData`), rendered and searched in the browser, cached in IndexedDB for one week | the server keeps nothing after a run (ADR 0009) |
