# 0007. Live text generation: select claims with Jev, summarize with a hosted open-weight model

- Status: Proposed
- Date: 2026-11-26

## Context

The local LLM was planned for three jobs: proposing claims for unmatched comments (live, on the critical path of every wave), labeling ideas at cleanup, and writing summaries when a reader opens a panel. The PRD expects the 2018 Intel Mac mini (CPU only, about 43 GB/s memory bandwidth) to be too slow for live use and leaves hosting open.

Evidence gathered on 2026-11-26:

- **Jev can select claims instead of an LLM writing them.** In a live probe (`eval/jev_probe.exs`), one request per comment asked "Does `comment` state a claim of its own?" (Noul) and "Which sentence states its main claim?" (Choice over the comment's sentences). It handled 5 of 6 cases, recognizing "Exactly." and "lol" as making no claim; the miss chose a defensible conclusion sentence. A selected claim is verbatim, so it cannot misquote anyone.
- **Hosted open-weight models cost almost nothing at this volume.** OpenRouter, checked 2026-11-26: Gemma 4 26B A4B from $0.0475 input and $0.18 output per million tokens, about 58 tokens/s at p50; Qwen3.6 35B A3B from $0.045 input and $0.65 output, about 31 tokens/s. A summary of 30 comments (about 3,000 tokens in, 150 out) costs roughly $0.0002 with Gemma.
- **No published benchmark compares these models on summarization faithfulness**; vendor roundups disagree. Both are reasoning models, so thinking must be turned off for low latency (the exact request parameter varies by provider and needs checking).
- **The Mac mini is unmeasured.** Generation is bandwidth-bound (a 3B-active model at 4-bit has a ceiling in the low tens of tokens/s there), but reading 3,000 tokens of comments on six AVX2 cores is likely the slower step. Only `llama-bench` on the machine will say.

## Decision (proposed)

1. Replace LLM claim proposals with Jev claim selection, if it holds up on the golden set. The live path would then need no LLM at all.
2. Label ideas with the same hosted model as summaries for now; try an extractive label (the selected claim of the member nearest the idea's centre) in the golden-set run, since it needs no LLM.
3. Write on-demand summaries with Gemma 4 26B A4B through OpenRouter, using the existing OpenAI-compatible adapter (`LLM_BASE_URL`, `LLM_MODEL`, `LLM_API_KEY`), with Qwen3.6 35B A3B as the comparison in the golden-set bake-off. Choose providers whose terms exclude training on prompts.
4. Keep the Mac mini for embeddings and overnight evaluation, and benchmark it before ruling it out for summaries.

## Consequences

The live path would depend on two hosted services (TypeSafe and an OpenRouter provider) instead of on-prem hardware. Public comment text would be sent to a third-party inference provider, which the privacy review should cover. Summary quality is unproven until the golden set measures faithfulness.
