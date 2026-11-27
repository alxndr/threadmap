@AGENTS.md

## ThreadMap project notes

- Product requirements and open questions: the PRD doc, https://claude.ai/artifact/PfXvU33bNNDDPnrFbTjQ7b. Technical decisions: ADRs in `docs/adr/`. There is no separate spec; the code, its tests and the ADRs describe the design.
- Record architectural decisions as ADRs in `docs/adr/` (process in `docs/adr/README.md`). Write one in the same commit as any change that is hard to reverse, crosses modules, chooses between real alternatives, or departs from the spec.
- Pipeline modules under `lib/thread_map/` must not depend on Phoenix.
- Determinism: any function iterating comments or ideas sorts by a stable key first (comment ID, then idea ID).
