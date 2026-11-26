# 0001. Record architecture decisions

- Status: Accepted
- Date: 2026-11-26

## Context

ThreadMap's design lives in a PRD and an implementation spec, both written before any code. As the build proceeds, choices will be made that those documents do not cover or that depart from them. Without a record, the reasons get lost and decisions get relitigated.

## Decision

Keep Architecture Decision Records in `docs/adr/`, in the lightweight format described by Michael Nygard: one numbered file per decision with Context, Decision and Consequences. The process is in `docs/adr/README.md`.

## Consequences

Each architectural change carries a small writing cost. Departures from the spec become visible in one place, and a reader can learn why the code looks the way it does without the original conversations.
