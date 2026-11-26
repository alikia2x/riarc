---
name: improve-instructions
description: Procedure for turning user corrections, recurring friction, and session mistakes into durable updates across `AGENTS.md`, `.agents/skills/`, or `docs/`. Activate when the user corrects agent behavior, asks to persist a lesson or workflow, or requests an audit of repository instructions.
---

# Improving Agent Instructions

Distill recurring user corrections and observed friction into concise rules in the single owning layer instead of repeating reminders in conversation.

## 1. Gather Concrete Evidence

1. Identify the exact mistake, violated boundary, missing precondition, or wasted exploration loop from the session or conversation transcript.
2. Separate one-off typos from recurring failure modes such as doc drift, missed verification steps, wrong VCS handling, or style violations.

## 2. Place Each Fix in One Layer

Keep each rule in one owning place so instructions do not duplicate and drift apart:

- Root `AGENTS.md` for repository-wide constraints and top-level doc pointers.
- `.agents/skills/<name>/SKILL.md` for task-scoped procedures and agent failure-mode rules.
- `docs/` for human-shared architecture, contracts, roadmaps, and runbooks.

## 3. Writing and Verification

- Follow `.agents/skills/docs-authoring/SKILL.md` and [Documentation Standards](../../../docs/guides/documentation.md).
- State the positive rule or direct prohibition (`Never ...`, `Do not ...`) together with the concrete technical reason in plain English.
- Ask the user before altering repository-wide policies in `AGENTS.md`, settled `docs/architecture/`, `docs/specs/`, or `docs/decisions/`.
- Reset `Reviewed: true` to `false` on any edited reviewed doc.
- Confirm all referenced paths exist and run `make lang-check` (or `make lint`).
