# 0002. One Phoenix app, no server database

- Status: Accepted
- Date: 2026-11-26

## Context

The PRD asks to cache data in the user's browser rather than on a back-end server (Risks: terms of storage and display), and defers server-side persistence (F9 stable result URLs, F10 back-end caching) to P3. The spec describes one Phoenix application whose pipeline modules know nothing about Phoenix.

## Decision

Generate one Phoenix 1.8 application, `thread_map`, at the repository root, without Ecto, mailer or gettext. The pipeline lives under `lib/thread_map/` as plain modules; LiveView and the TypeScript graph live under `lib/thread_map_web/` and `assets/`. Finished results are cached in `localStorage` by the browser.

## Consequences

No database to run or migrate, and no stored comment text on the server, which simplifies the privacy story. When F9 or F10 is picked up, Ecto (or another store) must be added and a new ADR written. A running job's state lives only in its supervised process, so a server restart loses in-progress analyses. Since ADR 0009, finished results are held only by the browser.
