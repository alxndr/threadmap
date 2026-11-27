# 0010. Deploy to Gigalixir's free tier from GitHub Actions, with the owner's Jev key

- Status: Accepted
- Date: 2026-11-27

## Context

ThreadMap needs an always-on Elixir server: GitHub Pages serves only static files, and TypeSafe's API accepts browser calls only from its own console, so Jev must be called from a server. Since ADR 0009 the server keeps nothing after a run, so memory peaks only during the one running analysis (about 200 MB for the largest HN thread), which fits Gigalixir's free tier: one always-on 0.5 GB instance, no sleeping, WebSockets supported. Visitors bringing their own key is deferred to a later version; for now every analysis uses the owner's key.

## Decision

- Host on Gigalixir's free tier, on the gigalixir-26 stack, as an Elixir release built by its standard buildpacks. Versions come from `.tool-versions` (Erlang 29.0.2, Elixir 1.20.1-otp-29, Node 26.13.1), which the buildpacks read and which has prebuilt packages for that stack. The phoenix-static buildpack runs `npm install` in `assets/` and then `mix assets.deploy`, which compiles first so Phoenix's colocated assets exist on a fresh build.
- Deploy from the existing CI workflow: a `deploy` job runs after the Elixir and TypeScript jobs pass on `main`, sets the app's config with the Gigalixir CLI, and `git push`es to Gigalixir.
- Keep the Jev key in the GitHub secret `TYPESAFE_API_KEY`; the deploy job copies it into the app's Gigalixir config (server-side environment). It never reaches the browser or the built assets. Gigalixir credentials are the secrets `GIGALIXIR_EMAIL` and `GIGALIXIR_API_KEY`; the app name is the repository variable `GIGALIXIR_APP_NAME` (the job is skipped until it is set).
- Production runs `THREADMAP_MODELS=jev`: Jev for every judgment and word-overlap embeddings for shortlisting, so no embedding server is needed. Startup fails with a clear message if `PHX_HOST` or the Jev key is missing.

## Consequences

Hosting costs nothing while the app fits 0.5 GB and is deployed at least every 30 days (Gigalixir scales an app to zero after 30 days without a deploy). Every visitor's analysis is billed to the owner's TypeSafe account, so a public URL needs usage limits. The free tier guarantees only a small CPU share; large threads should be timed there. Gigalixir's router drops WebSockets 60 minutes after an internal configuration reload, which LiveView reconnects from; a run in progress during that reconnect loses its progress updates.
