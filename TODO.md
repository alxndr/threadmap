# TODOs

## features

* [x] make a node grayed-out and/or italics after a user clicks on it to open up the popup
    * [x] link to other-node popups from the Connections list of a node popup
* [x] support more sites
    * [x] lobste.rs
    * [x] forum.kglw.net
    * [x] Bluesky
* [x] allow passing a URL param to specify the URL (to allow for linking to mapped threads, even if the results aren't cached for each user)
* [ ] about page
    * [ ] linking to [GitHub Sponsors page](https://github.com/sponsors/alxndr)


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


## ops

* [ ] decide: scheduled redeploy, so Gigalixir's free tier doesn't scale the app to zero (it does after 30 days without a deploy; warning email at 23 days)
    * plan: weekly `schedule` + `workflow_dispatch` in `ci.yml`; on scheduled runs, redeploy only if the last Gigalixir release is 21+ days old, by pushing an empty commit to Gigalixir only (pushing the same commit again doesn't build)
    * caveat: GitHub turns off scheduled workflows after 60 days without commits (it emails first; re-enabling is one click)
* [ ] move the PRD into this repo
* [ ] explore more funding options and remove the password gate


## eye candy

* [x] logo / favicon: nodes connected by lines, one root with 3+ leaf nodes
