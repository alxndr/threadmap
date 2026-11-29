# 0018. A daily Jev token budget, and at most 1,000 comments per run

- Status: Accepted
- Date: 2026-11-28

## Context

Every analysis runs on the owner's TypeSafe key (ADR 0010), so the public site is gated by a password (ADR 0011). Removing the password needs a cap on what visitors can spend. Jev bills input tokens only (third-party listings, about $0.042 per million; no official pricing page was found), and every response reports them in `usage.input_tokens`. Measured on 2026-11-28 with jev-1.14.0: 5,259 input tokens per comment on a 68-comment HN thread and 5,581 on a 277-comment one, about $0.015 and $0.065. Clod found no spend limit in TypeSafe's console.

Options considered: a cap on the TypeSafe account (none found), a global daily budget, per-visitor limits by IP, a per-run comment cap, a bot check, sharing finished maps on the server, and visitors' own keys. The global budget plus a per-run cap was chosen first.

## Decision

- `ThreadMap.Budget` keeps today's (UTC) count of Jev input tokens. The Jev adapter records the tokens each response reports.
- When a job is submitted, the queue reserves an estimate for it: 6,000 tokens per comment, slightly above what was measured. It refuses the job if tokens used + tokens reserved + the estimate would pass the day's limit. The reservation is released when the job ends, whether it succeeds, fails or crashes.
- The limit comes from `THREADMAP_DAILY_TOKEN_BUDGET`. The default is 25,000,000 tokens, about $1 a day or about 4,000 comments; it is a placeholder for the owner to set.
- A run analyzes at most 1,000 comments; larger threads are filled breadth-first up to it. The Confirm step offers the smaller of 1,000 and what today's remaining budget covers. When nothing is left, it says when the budget resets instead of offering Start.

## Consequences

The most visitors can spend in a day is the limit plus at most one job's overrun of its estimate. Counts live in memory, so a restart (usually a deploy) starts the day from zero and can let through up to one more day's budget. A running job's tokens count twice until it ends, so the budget refuses a little early rather than late. Threads larger than 1,000 comments are mapped only in part, the most visible comments first; the PRD's 10,000-comment requirement (F1) is no longer met by default. One visitor can still use the whole day's budget: per-visitor limits are a separate, later step.
