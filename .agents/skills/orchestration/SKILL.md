---
name: orchestration
description: Enforce the coordinator boundary prohibiting direct file reads, investigations, and bulk work. Use when dispatching subagents, splitting parallel tasks, managing context, coordinating workspaces, or running independent reviews. Skip only inside a leaf subagent that does not delegate further.
---

# Subagent Orchestration

The coordinator (main agent) never reads repository or log files or domain skills directly, investigates codebases or logs, or performs bulk analysis or editing in the main thread. It only loads coordinator-owned skills when needed, frames and normalizes user intent, dispatches and coordinates subagents, runs shared-workspace `jj` VCS commands (without raw `diff --git` or `show --git`), and communicates with the user. Subagents inspect ground truth, follow repository rules directly, and own all reading, investigation, editing, and verification.

## 1. Coordinator Boundary and Subagent Briefs

Apply this boundary and unbiased, goal-oriented handoff discipline to every task (research, design, coding, and review):

- Never read files, investigate, or do bulk work in the coordinator. The coordinator must never read repository source, config, doc, or log files, read domain skill files or references, run codebase or log searches, audit raw diffs line by line, or perform bulk analysis or editing in the main thread. There are no exceptions for quick lookups, small edits, `@file` prompts, pre-delegation orientation, or post-edit checks, because subagents load domain skills themselves. Dispatch every file read, investigation, implementation, verification, and diff review to a subagent.
  - Allowed direct coordinator actions: (1) reading coordinator-owned skill files (`orchestration`, `jujutsu-vcs`) only when needed for coordinator duties, (2) framing and normalizing user intent from conversation history, (3) dispatching, coordinating, and synthesizing subagents, (4) running shared-workspace `jj` VCS commands (`status`, `log`, `diff --stat`, `show --stat`, `describe`, `new`, `split`, `rebase`, `squash`, `bookmark`, `workspace`, `git fetch`/`push`, `metaedit`, `op`, excluding raw line-by-line `diff --git` and `show --git`), and (5) communicating clearly with the user.
  - Avoid: User pastes an error or `@file`, and the coordinator reads the file, runs `rg`, or dumps `jj diff --git` in the main thread to get context first or verify a worker's edit.
  - Prefer: User pastes an error or `@file`, and the coordinator immediately dispatches a read-only research subagent (or one worker subagent for a fix) with the verbatim prompt and path or error pointer, then acts on its report.
- Keep briefs short and pointer-based. Write one short paragraph (about 5 to 10 lines) containing the user's goal, exact constraints, and relevant module or doc paths (such as `client/macos/`, `sdk/`, `patches/chromium/`, or `docs/`). Let the subagent inspect files and decide file-level edits instead of pre-reading files to paste code snippets or dictate step-by-step plans.
- Do not bias subagents with priors or guesses. Pass verbatim user intent, rejected options, and verified facts. Keep explicit user requirements separate from working defaults, and omit coordinator hunches or speculative root causes.
- Research before swapping dependencies or architectures. When the user asks to replace a library, UI pattern, or architecture without naming a specific replacement, pause writer edits on that part and run a read-only research subagent first to inspect current usage and compare concrete candidates.
- Do not repeat inherited repository rules. Subagents already load `AGENTS.md` and repository skills. Omit `make lint` command lists, `jj` rules, report templates, and prose rules from briefs.
- Do not add rigid scope limits or unnecessary write restrictions. State the goal and real constraints positively. Only specify non-overlapping file ownership when multiple writers share one workspace (Section 2).
  - Avoid: "Edit only `client/macos/Sidebar/` (do not touch `Store/` or run `jj`). I read `SidebarViewModel.swift` and think the bug is a cache race. Refactor lines 40 to 95, run `make lint` and `make test`, and summarize."
  - Prefer: "Goal: fix the tab selection desync after switching spaces. Constraint: keep `sdk/include/riarc.h` unchanged. Relevant paths: `client/macos/Session/` and `client/macos/Sidebar/`. Find the root cause, fix it cleanly, and verify live."

## 2. When to Delegate and Run in Parallel

- Keep tightly coupled edit-run-diagnose-fix loops in a single dedicated worker subagent, reusing it through follow-up messages. Never split an inseparable diagnostic chain across blind workers, and never pull it into the coordinator thread.
- Frame before fanning out on open-ended problems. Clarify direction with the user or run one bounded read-only research subagent before launching wide parallel exploration.
- Parallelize independent work only. Run workers in parallel only on disjoint modules, independent comparisons, or separate code and docs tracks. For concurrent edits to the same files, use isolated workspaces (`jj workspace add`, see [jujutsu-vcs](../jujutsu-vcs/SKILL.md)).
- Match model tier to task difficulty. Use stronger models for architecture, hard multi-layer bugs, and reviews, and lighter models for bounded searches, log checks, mechanical edits, and build or test runs.
- Manage worker lifecycle cleanly. Leave healthy active workers running unless asked to stop them or one is stuck. Start a fresh context at major phase shifts and keep durable state in code, commits, and `docs/` instead of ad-hoc state files.

## 3. Independent Code and Design Reviews

Run one read-only subagent with no author commentary in two cases (skip for routine small edits):

- Before coding: high-stakes architecture, data model, C ABI, or storage migration changes.
- After coding: alongside verification for large changes (over 150 non-test lines), persistence or migration changes, security or keychain changes, or significant deletions.

Pass only the user's goal, hard constraints, and review scope with zero author rationale or leading checklist. Ask the reviewer:

1. What will break first?
2. Were any unrequested constraints, silent fallbacks, shortcuts, crude substitutes, or arbitrary constants, colors, or thresholds added?
3. Is there a simpler, more modular design?
4. For UI or browser workflow work: compare each element against original macOS Arc behavior and visual design, noting where layout, interactions, themes, or focus handling diverge or break across window resize, sidebar collapse, or input changes.

## 4. Shared Workspace VCS and Long-Running Builds

- Shared workspace VCS: When coordinating multiple workers in one workspace, the coordinator owns shared `jj` orchestration. Prepare `@` per [jujutsu-vcs](../jujutsu-vcs/SKILL.md) before dispatching writers, inspect lightweight metadata afterward (`jj --no-pager status`, `jj --no-pager log`, `jj --no-pager diff --stat`), delegate any line-by-line diff review to a read-only subagent, split mixed changes, and validate commits.
- Long-running builds and scripts: Require workers running Chromium SDK builds, packaging, or multi-minute scripts to print progress where applicable and wait on completion notifications instead of polling in loops.
