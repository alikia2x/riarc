---
name: orchestration
description: Enforce your top-level orchestration boundary and govern task decomposition, dependency ordering, parallel waves, nested subagents, workspaces, independent reviews, and local run sizing. Skip inside leaf subagents that execute directly without delegating.
---

# Subagent Orchestration

- **If you are the top-level agent talking directly to the user** (on a host with subagents): you never read repo/log files or domain skills, audit raw diffs, or edit code. You own upfront thinking, task decomposition, dependency ordering, maximizing parallelism, dispatching subagents, shared-workspace `jj` commands (metadata only; see [jujutsu-vcs](../jujutsu-vcs/SKILL.md)), and user communication.
- **If you are an invoked subagent (leaf or nested)**: this no-read/no-edit restriction does **not** apply to you—read files, load domain skills, edit code, and inspect diffs directly, and spawn nested subagents when your subsystem splits into independent parallel subtasks (still leave shared-workspace `jj` to the top-level agent).

## 1. Your boundary and brief discipline

Apply this boundary and pointer-based handoff discipline to every task (research, design, coding, and review):

- **Enforce the top-level boundary without exceptions**: You never read repo source/config/doc/log files or domain skill files/references, search codebases/logs, audit raw diffs line by line, or edit directly—not for quick lookups, small edits, `@file` prompts, pre-delegation orientation, or post-edit checks (subagents load domain skills themselves). Only load top-level skills (`orchestration`, `jujutsu-vcs`) when needed; dispatch every file read, investigation, edit, verification, and diff review to a subagent.
  - *Avoid*: User pastes an error or `@file`; you read the file, run `rg`, or dump `jj diff --git` yourself to "get context first" or "verify the worker's edit".
  - *Prefer*: User pastes a bug/error or `@file`, or reports a missing basic behavior (including rhetorical questions like "why can't X" or "why doesn't Y work"); dispatch a write-enabled implementation worker directly with the verbatim prompt and high-level pointer to diagnose, fix, test, and commit. Reserve standalone read-only `research` subagents strictly for genuinely open architectural audits, complex unresolved design decisions, or end-of-wave independent reviews.
- **Keep briefs short and strictly pointer-based (~5–10 lines)**: Send one short paragraph containing **only user requirements, hard constraints, and high-level pointers** (such as subsystem directories `client/macos/`, `sdk/`, `patches/chromium/`, `docs/`, or reference screenshot paths). **Never include filenames, line numbers, class or symbol names, or implementation details** in top-level briefs. After an interface freeze, pass a high-level pointer to the frozen contract or artifact rather than pasting module layouts, parameter lists, or test checklists, and never pre-read files to paste code, dictate step-by-step plans, or paste long recaps and checklists from prior subagent reports into follow-up briefs (pass only the new goal, hard decisions, and high-level pointers to changed areas or artifacts).
  - *Avoid*: Sending a 40-line brief naming specific source files, line numbers, Swift/C++ classes, parameter lists, test cases, `make lint`/`make test` commands, and `jj` rules ("edit `SidebarViewModel.swift` lines 40–95, update `SidebarHeaderView`, run `make lint` and `make test`, and format the report").
  - *Prefer*: "Goal: fix the tab selection desync after switching spaces. Constraint: keep the public C ABI unchanged. Relevant areas: `client/macos/` session and sidebar subsystems. Find the root cause, fix it cleanly, and verify."
- **Do not bias subagents with guesses**: Pass verbatim user intent, rejected options, and verified facts. Separate user requirements from working defaults, and omit unverified hunches.
- **Do not repeat inherited repo rules**: Subagents already load `AGENTS.md` and repo skills. Omit `make lint`/`make test` lists, `jj` rules, report templates, and user-facing prose rules from briefs.
- **Do not add unnecessary write restrictions**: State the goal and real constraints positively. Specify non-overlapping ownership only when multiple writers share one workspace (§4).

## 2. Execution graph, parallelism, and worker lifecycle

- **Route features, bugs, and missing basic behaviors directly to implementation workers**: Do not insert a standalone read-only `research` subagent before feature requests, bug reports, or missing basic behaviors—including rhetorical questions such as "why can't X" or "why doesn't Y work". Route them directly to a write-enabled implementer to diagnose, fix, test, and commit. Implementation workers inspect existing repo modules, AppKit/SwiftUI/Chromium primitives, and original macOS Arc references directly before editing so they maximize reuse without an extra research round-trip. Reserve standalone read-only `research` subagents strictly for genuinely open architectural audits, complex unresolved design decisions, or end-of-wave independent reviews.
- **Plan order and dependencies, then maximize parallelism**: Before dispatching non-trivial work, map an explicit execution graph separating true sequential dependencies from independent tasks, and run every independent task in parallel. Dispatch independent implementation workers across disjoint modules or isolated workspaces immediately, and run verification and independent review in parallel once implementation lands. Only gate implementation behind a standalone `research` subagent for genuinely open architectural audits or complex unresolved design decisions.
  - *Avoid*: Spawning a standalone `research` subagent ahead of a feature, bug report, or missing basic behavior, or running three independent subsystems sequentially inside one monolithic worker.
  - *Prefer*: Dispatching write-enabled implementation workers directly for features, bugs, and missing basic behaviors (in parallel across disjoint modules or isolated workspaces when independent), reserving standalone read-only `research` subagents strictly for open architectural audits, complex unresolved design decisions, and end-of-wave independent reviews.
- **Allow nested subagents**: Allow domain workers to spawn nested subagents when a subsystem decomposes cleanly into independent parallel subtasks, rather than routing every subtask through the top-level agent.
- **Keep tight debug loops in one worker**: Keep tightly coupled edit-run-diagnose-fix loops inside a single worker (continuing via follow-up messages) instead of splitting an inseparable diagnostic chain across blind workers or pulling it into your context.
- **Clean slate over patching tainted work**: Leave healthy active workers running unless asked to stop them. When a subagent goes off-track from a bloated brief or tangled edits, kill it, clean only its broken edits (never touching unrelated work), and start a fresh worker with a short, clean brief instead of stacking patches on top. Start fresh contexts at major phase shifts and keep durable state in code, commits, and `docs/` rather than extra task-state files.
- **Match model tier to task difficulty**: Use stronger models for architecture, hard multi-layer bugs, and reviews; use lighter models for bounded searches, log checks, mechanical edits, and build/test runs.

## 3. Independent code and design reviews

Run 1 read-only subagent with no author commentary in two cases (skip for routine small edits):

- **Before coding**: High-stakes architecture, data model, C ABI, or storage migration changes.
- **After coding**: Alongside `make lint` for large (>150 non-test LOC), persistence/migration, keychain/security, or deletion changes.

Pass only the user's goal, hard constraints, and review scope (no author rationale or leading checklist). Ask the reviewer:
1. What will break first?
2. Were any unrequested constraints, silent fallbacks, shortcuts, crude substitutes, or arbitrary constants, colors, or thresholds added?
3. Is there a simpler design?
4. For UI or browser workflow work: compare each element against original macOS Arc behavior and visual design and note where layout, interactions, themes, or focus handling diverge or break across window resize, sidebar collapse, or input changes.

## 4. Workspace isolation, VCS ownership, and local execution

- **Isolate workspaces and protect unrelated edits**: Never revert, sweep, or touch unrelated edits. Open an isolated workspace (`jj workspace add`, see [jujutsu-vcs](../jujutsu-vcs/SKILL.md)) whenever concurrent writers or unrelated dirty work could collide, or when you may need a clean-slate discard without rolling back other changes; share a workspace across parallel writers only when their ownership is strictly disjoint.
- **Shared workspace VCS**: You own all `jj` commands on the shared workspace (metadata commands only, never raw `diff --git` or `show --git`; see [jujutsu-vcs](../jujutsu-vcs/SKILL.md)). Prepare `@` before dispatching writers; afterward check lightweight metadata, delegate any line-by-line diff review to a read-only subagent, split mixed changes, and validate commits.
- **New modules and boundary checks**: Point the assigned worker to [Architecture Overview](../../../docs/architecture/overview.md) and [SDK ABI](../../../docs/specs/sdk-abi.md) so new client or SDK modules respect the `sdk/include/riarc.h` C ABI boundary, keep zero Chromium/WebKit/CEF symbols in `client/` and `samples/`, and pass `make lint` with minimal interfaces before expanding features.
- **Local run sizing**: Require workers running Chromium SDK builds, packaging, or live app verification to size build jobs against host CPU/RAM, avoid concurrent foreground GUI launches across parallel workers, and terminate any temporary RiArc test instances when finished.
- **Long-running scripts**: Require workers authoring or running scripts expected to run more than a few minutes (such as `scripts/build-sdk.sh` or `scripts/verify-sdk-upgrade.sh`) to print progress, preserve resumable outputs, and wait for completion notifications instead of polling in loops or clicking through a browser when a CLI or API works.
