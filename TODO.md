# TODOs

## features

* [ ] support more sites
    * [ ] lobste.rs
    * [ ] forum.kglw.net
    * [ ] Bluesky


## bugs

* [x] unusual behavior: the popup shows an entry in both a "rebutted by" listitem *and* an "extended by" entry, "So, it’s probably just christian symbolism., 1 reply" (see most recent screenshot in `~/Desktop/`)
    * not a data bug: two ideas that reply to each other (a rebuttal, then the original author answering back) have an edge each way; the popup now shows both on one line per neighbouring idea
* [ ] a comeback to a rebuttal is often classified "extends" where a reader would say "rebuts" (e.g. HN 50619466: silverFork's reply to cogman10); revisit Jev's relation question and re-test it live


## refactors

* [ ] can we trim down the number of requests we make to Jev at all?


## ops

* [ ] decide: scheduled redeploy, so Gigalixir's free tier doesn't scale the app to zero (it does after 30 days without a deploy; warning email at 23 days)
    * plan: weekly `schedule` + `workflow_dispatch` in `ci.yml`; on scheduled runs, redeploy only if the last Gigalixir release is 21+ days old, by pushing an empty commit to Gigalixir only (pushing the same commit again doesn't build)
    * caveat: GitHub turns off scheduled workflows after 60 days without commits (it emails first; re-enabling is one click)
* [ ] move the PRD into this repo
* [ ] explore more funding options and remove the password gate


## eye candy

* [x] logo / favicon: nodes connected by lines, one root with 3+ leaf nodes
