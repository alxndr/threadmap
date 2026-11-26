# 0003. Every model call goes behind a behaviour

- Status: Accepted
- Date: 2026-11-26

## Context

The pipeline uses three kinds of model: an embedder, Jev (TypeSafe) as matcher, and a local open-weight LLM for proposing claims, labels and summaries. Which model fills each role is an open question in the PRD, and unit tests must be deterministic and run with no network.

## Decision

Define four behaviours (`Embedder`, `Matcher`, `Proposer`, `Summarizer`) under `ThreadMap.Models`, choose the implementation for each by application config, and validate every adapter output against its type before it reaches the pipeline. Tests use Mox mocks for single calls and a scripted lookup-table fake for whole-thread runs.

## Consequences

Swapping a model is a config change. Unit tests prove pipeline decisions, not model quality; model quality is measured separately on the golden set. Adapters carry the burden of output validation, which is also the main defense against comments that try to steer the model.
