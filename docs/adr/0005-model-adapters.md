# 0005. Model adapters: bundled Jev questions and schema-constrained local LLM

- Status: Accepted
- Date: 2026-11-26

## Context

The spec defines `same_idea(context, claim)` as one call per comment and idea pair. A comment is scored against a shortlist of up to 8 ideas plus its parent's, and TypeSafe's guidance is to bundle questions that share the same state into one request: the state is read and paid for once, and questions run in parallel. Comments are untrusted text that may try to steer a model (PRD: prompt injection).

## Decision

- `ThreadMap.Models.Jev` calls `POST /v1/systemone` with the comment as structured state (`post_title`, `parent_comment`, `reply.own_words`, `reply.quoted_text`) and never puts comment text inside a question. Relation is one Choice; same-idea and same-claim are Nouls whose probability the pipeline compares to its 0.67 threshold. The model is pinned to `jev-1.14.0` because the threshold is tuned against it.
- The adapter also exports `same_idea_many/2`, one request with one Noul per claim. `ThreadMap.Matching` uses it when an adapter exports it and falls back to `same_idea/2` otherwise. It is deliberately not a behaviour callback, so other adapters and Mox mocks need not implement it.
- Every question's wording lives in `ThreadMap.Models.Questions`.
- `ThreadMap.Models.OpenAICompatible` serves the embedder, proposer and summarizer from OpenAI-compatible servers (llama.cpp's `llama-server` on the Mac mini). Comment text goes in the user message as JSON, the system message says it is data, outputs are constrained by JSON schema with temperature 0, and outputs are validated (claims non-empty, at most 40 words, at most 5 per comment; labels at most 12 words).

## Consequences

Jev requests per comment fall from up to 9 scoring calls to 1. The question wording has not yet been tested against the live API; the TypeSafe guidance is to probe it with representative, hard and negative cases (including sarcasm) before trusting it, which belongs with the golden-set work. Summaries are returned whole rather than streamed, a simplification of the spec's "streamed as it is written".
