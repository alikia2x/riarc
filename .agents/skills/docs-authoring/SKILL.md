---
name: docs-authoring
description: Guide for creating, organizing, updating, and reviewing plain-Markdown documentation under `docs/`, plus syncing engineering findings and code changes back into existing pages. Activate when drafting specs, plans, roadmaps, decisions, RFCs, external browser research, ideas, or updating docs after code changes.
---

# Documentation Authoring (`docs/`)

RiArc stores all project knowledge in plain Markdown files under `docs/` without a separate documentation site. Follow [Documentation Standards](../../../docs/guides/documentation.md).

## 1. Directory Placement

Check [docs/README.md](../../../docs/README.md) and the owning directory first to see whether a topic already has an existing page before creating a new file:

- `docs/architecture/`: Settled system topology and engine hosting.
- `docs/specs/`: Normative product rules and C ABI contracts (`sdk/include/riarc.h`).
- `docs/decisions/`: Numbered hard-to-reverse decisions (`0001-...md`). Keep accepted records unchanged, and supersede older ones with a new numbered entry.
- `docs/rfcs/`: Subsystem and C ABI proposals written before or during implementation.
- `docs/plans/`: Active roadmaps and delivery plans separating **Current State**, **Planned Direction**, and **Open Decisions**.
- `docs/guides/`: Task-oriented developer instructions and verification steps.
- `docs/research/`: Dated external product analyses (Arc, Yab) and upstream browser notes.
- `docs/ideas/`: Early exploratory notes (`Status: Draft`) before formal planning.

## 2. Metadata and Review Rules

Add the metadata list directly beneath `# Title`:

```markdown
- DocType: reference | explanation | how-to | plan | tutorial
- Status: Draft | Planned | Accepted | Implemented | Superseded
- Reviewed: false | true
- Updated: YYYY-MM-DD
```

- Omit `Status` on evergreen `architecture/`, `specs/`, and `guides/` pages unless needed.
- Never set `Reviewed: true`. Whenever you edit an existing page marked `Reviewed: true`, reset `Reviewed` to `false` so a human reviews the diff.

## 3. Writing Standards

- Open with the subject directly, skipping meta-openings (`This document describes...`).
- Write plain English without em dashes, semicolons in prose, arrows in prose, marketing adjectives, metaphors, or bold summary labels on every bullet.
- Separate verified facts, settled human decisions, and unresolved choices. Place unresolved options under `## Open Decisions` or ask the user directly.
- Keep links relative to tracked repository files. Never link to gitignored folders (`engine/`, `build/`, `references/`, `tools/arc-archive/`).
- Keep all text in English. `scripts/check-language.py` rejects non-English characters during `make lint`.

## 4. Syncing Docs After Code Changes

1. Inspect `jj diff -s --no-pager` before finishing implementation work.
2. When a change alters external behavior, commands, C ABI contracts, or module status, edit the owning `docs/` page in place.
3. Update confirmed facts, file paths, CLI commands, and `Current State` entries in `docs/plans/` autonomously (resetting `Reviewed: true` to `false`). Ask the user before changing `docs/architecture/`, `docs/specs/`, `docs/decisions/`, `docs/rfcs/`, or roadmap priorities in `docs/plans/`.
4. Run `make lang-check` (or `make lint`) after any edit under `docs/`.
