# Documentation Standards and Taxonomy

This document specifies the categorization, lifecycle rules, and writing standards for documentation in docs/.

## Purpose Taxonomy

Documentation is divided into physical directories by operational purpose. A document must fulfill one primary role and avoid mixing conflicting purposes.

Directory layout:

```text
docs/
├── README.md              Global documentation index and map
├── architecture/          Current system topology and host integration
├── specs/                 Current product and C ABI contracts
├── rfcs/                  Future architectural plans and design proposals
├── guides/                Developer workflows, operations, and runbooks
└── research/              Auxiliary investigation, forensics, and upstream references
```

### Current State: architecture/ and specs/

These documents describe existing code and established system behavior.

Requirements:
- Strict evergreen invariant: content must remain accurate over time without requiring updates as unrelated work proceeds.
- Write in third-person declarative statements (e.g. "The adapter synchronizes visibility", "The client owns the top-level window").
- Never use temporal markers such as currently, soon, planned, or WIP.
- State invariants and architectural boundaries directly without defensive disclaimers or implementation status logs.
- specs/product-model.md defines data schemas, state machines, and UX invariants.
- specs/sdk-abi.md defines stable C ABI contracts, handle types, function tables, and event lifetimes. Internal Chromium C++ types must never appear in public specifications.

### Future Plans: rfcs/

These documents propose changes, new subsystems, and architectural evolution before implementation.

Requirements:
- State machine lifecycle: every RFC must declare its status in the front matter: Draft, Accepted, Implemented, or Superseded.
- Detail the problem context, proposed C ABI or architecture boundary, alternatives considered, and trade-offs.
- Once an RFC is implemented, its normative contracts are incorporated into architecture/ or specs/. The original RFC remains immutable as an architectural decision record.

### Developer Guides: guides/

These documents provide task-oriented procedures, workflows, and runbooks.

Requirements:
- Task-oriented: focus on concrete actions (compiling the engine, running contract tests, writing documentation).
- Operational verification: commands and steps must run cleanly against the active repository tooling.
- Factual and concise: exclude theoretical digressions not required to complete the task.

### Auxiliary Research: research/

These documents capture reverse engineering findings, upstream investigations, and exploratory spikes.

Requirements:
- Contextual evergreen: documents capture technical observations at the time of investigation.
- Clearly identify external subjects (e.g. Arc binary schemas, upstream Chromium autocomplete internals).
- Exploratory material in this directory does not constitute an accepted system contract or public ABI commitment.

## Writing and Language Standards

Language:
- All documentation must be written in English. Non-English characters are rejected by scripts/check-language.py during make lint.

Tone and style:
- State concrete capabilities, invariants, and verified limits directly without defensive disclaimers or legalistic hedging.
- Strictly avoid phantom disclaimers: do not fabricate unmentioned requirements (B, C, D) to proclaim that "A does not imply B, prove C, or guarantee D", and do not write CYA (Cover Your Ass) hedging.
- Strictly avoid corporate jargon and audit theatre (e.g. gatekeeper, probe, audit evidence chain, non-repudiation, acceptance matrix, fingerprint/baseline verification, canary rollout, fault injection).
- Avoid first-person pronouns (I, we, our).
- Prohibit speculative phrasing (e.g. "we could possibly", "a first step might be"). State accepted design choices directly.
- Avoid decorative formatting: no ASCII art borders, no repetitive horizontal rules, no decorative emojis, and no excessive bolding on list items.
- Maintain documentation boundaries: automated agents must not modify documentation files without explicit user instructions; obsolete sections caused by code changes must be surfaced as notices in conversation.

References and links:
- Markdown links must only target tracked repository files.
- Never link to gitignored paths such as engine/ or build/.
- Upstream Chromium classes, functions, and source files must be formatted as verbatim inline code identifiers and explicitly identified as external upstream references.
- C ABI symbols (handles, functions, structs, status codes) must strictly match sdk/include/riarc.h.
