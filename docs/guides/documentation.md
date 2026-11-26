# Documentation Standards

- DocType: reference
- Reviewed: false
- Updated: 2026-11-26

RiArc stores all project knowledge in plain Markdown files under `docs/`. No separate documentation site or build pipeline is used.

## Information Placement

Keep each kind of information in one place so files stay easy to find and do not drift apart:

- Store architecture, contracts, decisions, roadmaps, guides, research notes, and early ideas under `docs/`.
- Store repository-wide rules in `AGENTS.md` and task-specific agent instructions in `.agents/skills/`.
- Keep local implementation details in code comments beside the code they explain.

## Directory Taxonomy

Documentation is grouped by purpose under `docs/`:

```text
docs/
├── README.md              Global documentation index
├── architecture/          Current system topology and engine hosting
├── specs/                 Current product rules and C ABI contracts
├── decisions/             Numbered architectural and product decisions
├── rfcs/                  C ABI and subsystem design proposals
├── plans/                 Active roadmaps and multi-step plans
├── guides/                Task-oriented developer instructions
├── research/              External product analyses and upstream notes
└── ideas/                 Early exploratory notes
```

### Decisions, RFCs, and Plans

- **Decisions (`decisions/`)**: Numbered records (`0001-...md`) capturing why a hard-to-reverse choice was made, which alternatives were rejected, and when to revisit the choice. Keep accepted records unchanged. When a choice changes, add a new numbered record and mark the older one `Superseded`.
- **RFCs (`rfcs/`)**: Concrete subsystem and C ABI designs written before implementation. Once implemented, merge normative behavior into `architecture/` or `specs/` and mark the RFC `Implemented`.
- **Plans (`plans/`)**: Active roadmaps and multi-step delivery plans. Every plan separates **Current State** from **Planned Direction** and **Open Decisions**.

### Current Behavior (`architecture/` and `specs/`)

Pages in `architecture/` and `specs/` describe existing code and settled contracts. Write in third-person present tense without temporal labels such as currently, soon, planned, or WIP. Keep internal Chromium C++ types out of `specs/sdk-abi.md`.

### Research (`research/`) and Ideas (`ideas/`)

- **Research (`research/`)**: Dated investigations of Arc, Yab, and upstream browser internals. Notes here record external evidence and do not establish RiArc contracts.
- **Ideas (`ideas/`)**: Early unscheduled thoughts marked `Status: Draft`. When an idea matures into a plan or decision, keep a link to the owning document.

## Metadata and Review Status

Every new or updated file under `docs/` places a metadata list directly below its `# Title`:

```markdown
- DocType: reference | explanation | how-to | plan | tutorial
- Status: Draft | Planned | Accepted | Implemented | Superseded
- Reviewed: false | true
- Updated: YYYY-MM-DD
```

- Set `DocType` to match the single goal of the page: `tutorial` for a linear walkthrough, `how-to` for task steps, `reference` for lookup contracts, `explanation` for rationale or analysis, and `plan` for current status plus upcoming work.
- Omit `Status` on `architecture/`, `specs/`, and `guides/` pages unless needed.
- Never set `Reviewed: true` from an automated agent. Whenever an agent edits a page marked `Reviewed: true`, reset `Reviewed` to `false` so a human reviews the diff.

## Writing Style

Write plain, direct English that states concrete system behavior and technical trade-offs clearly.

### Sentences and Punctuation

- Open with the subject directly. Skip meta-openings such as `This document defines...` or `This directory stores...`.
- Do not use em dashes (`—`) or semicolons (`;`) in prose. Split independent ideas into separate sentences.
- Split distinct sequential actions into separate sentences or numbered steps instead of chaining them with `and`.
- Avoid packing long lists of directories, classes, or flags into a single narrative sentence with commas and parenthetical notes. Move dense enumerations into a structured list or table.
- Keep parentheses brief (for an acronym or single path), never full clauses.
- Avoid arrows (`->`) in running prose. Use `from ... to ...` or `maps ... into ...`.

### Prose and Formatting

- Do not prepend bold summary labels (`**Label**: ...`) to every bullet point. Reserve bold lead-ins for concrete defined terms, document types, or named configuration fields.
- Introduce every table with a complete sentence, keep cells concise, and limit tables to roughly four columns.
- Write in literal technical terms. Avoid marketing adjectives (`seamless`, `robust`, `comprehensive`, `production-grade`), metaphors (`backbone`, `umbrella`, `silver bullet`, `north star`), slang (`nuke`, `bleeding edge`), corporate jargon (`guardrails`, `hygiene`, `deliverable`, `surface area`, `blast radius`, `audit`), and legalistic disclaimers.
- Drop filler contrasts (`instead of`, `rather than`) when stating the positive requirement directly is clear and unambiguous. Keep contrasts only for real design trade-offs.

### Links and Verification

- Write all documentation and skills in English. `scripts/check-language.py` rejects non-English characters during `make lint`.
- Use relative links targeting tracked repository files only. Never link to gitignored paths such as `engine/`, `build/`, `references/`, or `tools/arc-archive/`.
- Format C ABI symbols to match `sdk/include/riarc.h`, and mark upstream Chromium classes or files as external references.
- Run `make lang-check` (or `make lint`) after editing any file under `docs/` or `.agents/`.

## Documentation Sync Boundary

When code changes alter external behavior, commands, or module state, update the owning `docs/` page in place:

- Automated agents may autonomously update confirmed implementation facts, file paths, commands, `Current State` entries in `docs/plans/`, and objective measurements (resetting `Reviewed: true` to `false`).
- Changing settled `architecture/` principles, `specs/` contracts, `decisions/`, `rfcs/`, or roadmap priorities in `docs/plans/` requires explicit user confirmation.
