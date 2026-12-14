---
name: orchestration
description: Enforce the coordinator boundary prohibiting direct file reads, investigations, and bulk work. Use when dispatching subagents, splitting parallel tasks, managing context, coordinating workspaces, running independent reviews, or sizing local runs. Skip only inside a leaf subagent that does not delegate further.
---

# Subagent Orchestration

The coordinator (main agent) never reads repo/log files or domain skills directly, investigates codebases or logs, or does bulk analysis or implementation in the main thread. It only loads coordinator-owned skills when needed, frames and normalizes user intent, dispatches and coordinates subagents, runs shared-workspace `jj` VCS commands (without raw `diff --git`/`show --git`), and communicates with the user—letting subagents inspect ground truth, follow repo rules directly, and own all reading, investigation, editing, and verification.

## 1. Coordinator boundary and subagent briefs

Apply this hard boundary and unbiased, goal-oriented handoff discipline to every task (research, design, coding, and review):

- **Never read files, investigate, or do bulk work in the coordinator**: The coordinator must **never** read repo source/config/doc/log files or domain skill files/references, run codebase/log searches, audit raw diffs line by line, or do bulk analysis or editing in the main thread—no exceptions for quick lookups, small edits, `@file` prompts, pre-delegation orientation, or post-edit checks (subagents load domain skills themselves). Dispatch every file read, investigation, implementation, verification, and diff review to a subagent.
  - *Allowed direct coordinator actions*: (1) reading coordinator-owned skill files (`orchestration`, `jujutsu-vcs`) only when needed for coordinator duties, (2) framing and normalizing user intent from conversation history, (3) dispatching, coordinating, and synthesizing subagents, (4) running shared-workspace `jj` VCS commands (such as `status`, `log`, `diff --stat`, `show --stat`, `describe`, `new`, `split`, `rebase`, `squash`, `bookmark`, `workspace`, `git fetch`/`push`, `metaedit`, and `op`—excluding raw line-by-line `diff --git` and `show --git`), and (5) communicating clearly with the user.
  - *Avoid*: User pastes an error or `@file`; coordinator reads the file, runs `rg`, or dumps `jj diff --git` in the main thread to "get context first" or "verify the worker's edit".
  - *Prefer*: User pastes an error or `@file`; coordinator immediately dispatches a read-only `research` subagent (or one worker subagent for a fix) with the verbatim prompt and path/error pointer, then acts on its report.
- **Keep briefs short and pointer-based**: Write one short paragraph (about 5–10 lines) with the user's goal, exact constraints, and relevant module or doc paths (such as `client/macos/`, `sdk/`, `patches/chromium/`, or `docs/`). Let the subagent inspect files and decide file-level edits instead of pre-reading files to paste code or dictate step-by-step plans.
- **Do not bias subagents with guesses**: Pass verbatim user intent, rejected options, and verified facts. Keep user requirements separate from working defaults, and omit your own hunches.
- **Research before swapping dependencies or architectures**: When the user asks to replace a library, UI pattern, or architecture without naming the replacement, pause writer edits on that part and run a read-only `research` subagent first to inspect current usage and compare real candidates.
  - *Avoid*: User asks for a better modal or sharing menu pattern; coordinator guesses an API from a quick hunch and immediately tells writers to migrate.
  - *Prefer*: User asks for a better modal or sharing menu pattern; coordinator pauses edits on that surface, runs a read-only `research` subagent to compare options against original macOS Arc and current needs, then decides or asks the user with that evidence.
- **Do not repeat inherited repo rules**: Subagents already load `AGENTS.md` and repo skills. Omit `make lint` command lists, `jj` rules, report templates, and user-facing prose rules from briefs.
- **Do not add unnecessary write restrictions**: State the goal and real constraints positively. Only specify non-overlapping file ownership when multiple writers share one workspace (§2).
  - *Avoid*: "Edit only `client/macos/Sidebar/` (do not touch `Store/` or run `jj`). I read `SidebarViewModel.swift` and think the bug is a cache race; split it into lines 40–95, run `make lint` and `make test`, and report a summary."
  - *Prefer*: "Goal: fix the tab selection desync after switching spaces. Constraint: keep `sdk/include/riarc.h` unchanged. Relevant paths: `client/macos/Session/` and `client/macos/Sidebar/`. Find the root cause, fix it cleanly, and verify."

## 2. When to delegate and run in parallel

- **Keep tight debug loops in one worker**: Run tightly coupled edit-run-diagnose-fix loops inside a **single** dedicated worker subagent (reusing it via follow-up messages). Never split an inseparable diagnostic chain across blind workers, and never pull it into the coordinator thread.
- **Frame before fanning out**: On open-ended problems, clarify direction with the user—or run one bounded read-only `research` subagent—before launching wide parallel exploration.
- **Parallelize independent work only**: Run workers in parallel only on disjoint modules, independent comparisons, or separate code vs. docs tracks. For concurrent edits to the same files, use isolated workspaces (`jj workspace add`, see [jujutsu-vcs](../jujutsu-vcs/SKILL.md)).
- **Match model tier to task difficulty**: Use stronger models for architecture, hard multi-layer bugs, and reviews; use lighter models for bounded searches, log checks, mechanical edits, and build/test runs.
- **Manage worker lifecycle cleanly**: Leave healthy active workers running unless asked to stop them or one is stuck. Start a fresh context at major phase shifts and keep durable state in code, commits, and `docs/` instead of extra state files.

## 3. Independent code and design reviews

Run 1 read-only subagent with no author commentary in two cases (skip for routine small edits):

- **Before coding**: High-stakes architecture, data model, C ABI, or storage migration changes.
- **After coding**: Alongside `make lint` for large (>150 non-test LOC), persistence/migration, keychain/security, or deletion changes.

Pass only the user's goal, hard constraints, and review scope (no author rationale or leading checklist). Ask the reviewer:
1. What will break first?
2. Were any unrequested constraints, silent fallbacks, shortcuts, crude substitutes, or arbitrary constants, colors, or thresholds added?
3. Is there a simpler design?
4. For UI or browser workflow work: compare each element against original macOS Arc behavior and visual design and note where layout, interactions, themes, or focus handling diverge or break across window resize, sidebar collapse, or input changes.

## 4. VCS ownership, module boundaries, and local execution

- **Shared workspace VCS**: The coordinator owns all shared-workspace `jj` commands. Prepare `@` per [jujutsu-vcs](../jujutsu-vcs/SKILL.md) before dispatching writers; afterward, check lightweight metadata (`jj --no-pager status`, `jj --no-pager log`, `jj --no-pager diff --stat`), delegate any line-by-line diff review to a read-only subagent, split mixed changes, and validate commits.
- **New modules and boundary checks**: Point the assigned worker to [Architecture Overview](../../../docs/architecture/overview.md) and [SDK ABI](../../../docs/specs/sdk-abi.md) so new client or SDK modules respect the `sdk/include/riarc.h` C ABI boundary, keep zero Chromium/WebKit/CEF symbols in `client/` and `samples/`, and pass `make lint` with minimal interfaces before expanding features.
- **Local run sizing**: Require workers running Chromium SDK builds, packaging, or live app verification to size build jobs against host CPU/RAM, avoid concurrent foreground GUI launches across parallel workers, and terminate any temporary `Riarc` test instances when finished.
- **Long-running scripts**: Require workers authoring or running scripts expected to run more than a few minutes (such as `scripts/build-sdk.sh` or `scripts/verify-sdk-upgrade.sh`) to print progress, preserve resumable outputs, and wait for completion notifications instead of polling in loops or clicking through a browser when a CLI or API works.
