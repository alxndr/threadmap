# 0012. Fewer Jev requests: bundle what shares state, cache pair answers

- Status: Accepted
- Date: 2026-11-28

## Context

A run on a 276-comment HN thread (50651117) made 3,121 Jev requests. Most went to reconciliation: `same_claim`, one request per pair of nearby ideas, made 2,111 (68%). The next largest were the per-reply steps: the relation (221 requests), the same-idea scores (225) and the claim choice (226). Fewer requests mean less latency, less rate-limit pressure and a lower bill. Any change must keep the judgments the same, because the match threshold and question wordings were tuned on them.

Options measured on that thread:

- **Bundle each idea's `same_claim` comparisons into one request** (one claim against up to 8 others). This made about a tenth as many requests, but it flipped the merge decision on 23 of 300 checked pairs, against 5 for asking the same pairs again one at a time. Most of the flips were false merges: each answer was swayed by the other claims in the shared state (`eval/same_claim_bundle_probe.exs`).
- **Compare each idea with fewer neighbours.** Jev mode shortlists candidates with word-overlap embeddings, so real duplicates often rank far down the list. Going from 8 neighbours to 4 kept about 13 of the 18 merges that 8 neighbours keep.
- **Ask a reply's relation and its same-idea scores in one request.** Both already read exactly the same state, so the model sees nothing new.
- **Remember `same_claim` answers within a run.** The final cleanup compares many pairs that a wave already compared.

## Decision

- Matching asks the relation and the same-idea scores together when the matcher exports `classify_and_score/2`, which Jev does. The ideas are scored speculatively, before the relation is known, and the decisions in code stay the same. For a comeback, the relation question needs the replier's earlier comment, which the same-idea questions must not see, so a comeback still takes two requests.
- Each run keeps a cache of `same_claim` answers, keyed by the unordered pair of claim texts (`Reconcile.new_cache/0`).
- `same_claim` stays one pair per request, and the neighbour count stays at 8.

## Consequences

The same thread now takes 2,735 requests (−12%). `same_claim` is still about 70% of all requests. The way to cut that substantially is better embeddings, which would make the shortlist tighter so fewer neighbours are needed; Jev mode does not use them today, to avoid running an embedding server. Bundling the claim choice (`propose`) into the same request would save about another 8%. It needs the comment's sentences in the shared state, so it must first be probed for sway.
