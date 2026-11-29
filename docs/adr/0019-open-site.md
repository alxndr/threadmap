# 0019. Open the site: the daily budget replaces the password

- Status: Accepted
- Date: 2026-11-28

## Context

ADR 0011 put one shared password in front of every page, because every analysis spends the owner's TypeSafe credit and nothing limited it. ADR 0018 now caps that spending: about $1 a day by default, with at most 1,000 comments per run.

## Decision

Remove the password gate (`ThreadMapWeb.SiteGate`, the `SITE_PASSWORD` startup check and its deploy step). Anyone with the URL can use the site, within the daily budget. The deploy job sets `THREADMAP_DAILY_TOKEN_BUDGET` from the repository variable of that name, or 25,000,000 tokens.

## Consequences

The worst case is the daily budget, plus up to one more day's worth if the app restarts mid-day. One visitor can still use a whole day's budget, leaving none for others; per-visitor limits are the next step if that happens. The `SITE_PASSWORD` GitHub secret and Gigalixir setting are no longer read and can be deleted.
