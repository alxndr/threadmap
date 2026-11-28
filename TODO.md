# TODOs

## features

* [ ] support more sites
    * [ ] lobste.rs
    * [ ] forum.kglw.net
    * [ ] Bluesky


## ops

* [x] run lint/check/test via GitHub Actions on every merge/commit to main
    * [x] GitHub Action to deploy to Gigalixir
    * [ ] decide: scheduled redeploy, so Gigalixir's free tier doesn't scale the app to zero (it does after 30 days without a deploy; warning email at 23 days)
        * plan: weekly `schedule` + `workflow_dispatch` in `ci.yml`; on scheduled runs, redeploy only if the last Gigalixir release is 21+ days old, by pushing an empty commit to Gigalixir only (pushing the same commit again doesn't build)
        * caveat: GitHub turns off scheduled workflows after 60 days without commits (it emails first; re-enabling is one click)
* [ ] move the PRD into this repo
* [ ] explore more funding options and remove the password gate


## eye candy

* [x] logo / favicon: nodes connected by lines, one root with 3+ leaf nodes
