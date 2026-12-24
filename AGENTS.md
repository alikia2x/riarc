# Contributor and Agent Guide

This document defines repository standards, architecture boundaries, and workflow conventions for contributors and automated agents.

## Project Overview

riarc is a native macOS browser implementing the Arc workflow on top of a custom Chromium SDK.

The core principles:
1. Native macOS client: AppKit owns windows, Chromium content hosting, and sidebar presentation. SwiftUI renders sidebar content and its state-driven interactions.
2. Decoupled data model: Spaces, profiles, pinned tabs, and folders persist in SQLite. Chromium web contents are runtime attachments.
3. Inversion of control: Chromium runs as a headless rendering host. The AppKit client owns top-level windows and user commands.
4. Kernel upgrade resilience: Chromium version upgrades must only touch the SDK adapter; client code and test fixtures remain unchanged.

## Pragmatic Engineering and Anti-Defensiveness

### No Phantom Disclaimers
- Address only the explicit scope requested.
- Do not fabricate unmentioned requirements (B, C, D) just to proclaim that "A does not imply B, prove C, or guarantee D".
- Do not write legalistic disclaimers or defensive hedging in technical documents, pull requests, or conversational responses (e.g., "does not constitute proof of...", "cannot be claimed as...", "this is not...", "does not guarantee...", "while this passes, it does not prove extreme concurrency safety...").
- State what the system does and its verified limits plainly; do not write CYA (Cover Your Ass) contracts.

### No Jargon Theater and Audit Fiction
- Strictly avoid pseudo-rigorous corporate jargon and audit theatre in code, commit messages, documentation, and chat:
  Avoid buzzwords such as gatekeeper, probe, audit evidence chain, non-repudiation, acceptance matrix, fingerprint/baseline verification, canary rollout, fault injection drills, and fixture paranoia.
- Describe technical mechanisms by their concrete system role (e.g. validator, assertion, callback, schema check) without bureaucratic embellishments.

### No Performative Introspection
- When corrected or when an implementation fails, never write meta-introspective essays or long emotional self-criticisms (e.g. analyzing why the agent "failed to take ownership" or "sought a comfortable appearance of prudence").
- Acknowledge the specific technical flaw in one direct sentence, revert the invalid state, and fix the code. Act as a pragmatic engineer, not a bureaucrat presenting a self-criticism speech.

### No Paranoid Defensive Coding
- Trust system boundaries: Validate inputs strictly at runtime entry boundaries (C ABI entry points, external file loaders, IPC handlers).
- Once inside the application domain, trust the static type system (C++20, Swift, Rust).
- Do not write redundant null/nil checks, fallback defaults, or defensive type guards for values already validated upstream.
- Do not wrap internal logic in catch-all try-catch or @catch blocks that silently swallow exceptions or return arbitrary fallbacks. Let unexpected errors bubble to centralized error handling.

### Testing Principles
Tests guard externally visible behavior and provide a safety net for future refactorings, not to inflate coverage metrics or take snapshots of internal implementations:
- Test public behavior, not implementation details:
  Tests must interact exclusively through public APIs, SDK entry points, or protocol interfaces, asserting on returned values, final persistence states, or emitted domain events.
  Do not mock private methods, assert on internal execution paths, or inspect temporary variable state. When internal logic is rewritten without altering external behavior, tests must continue to pass without modification.
- Deterministic and zero-flakiness:
  Do not rely on fragile real-time timeouts (such as arbitrary millisecond sleeps) or uncoordinated network races. Use virtual clocks or explicit synchronization for time-dependent logic.
  Every test must be self-contained and idempotent, never relying on execution order or residual database state from preceding cases.
- Meaningful business contracts:
  Test descriptions must clearly describe the scenario and expected outcome, acting as readable specifications of system behavior.
  Do not write tautological assertions that only re-verify compiler types, and do not introduce ad-hoc test suites or arbitrary AST/regex scanners masquerading as architectural tests.
- Never mutate existing test assertions to make a code edit pass:
  Do not modify, weaken, or delete an existing test assertion simply to make a code change pass. If an existing test fails after a code edit, treat the code edit as a regression unless the user explicitly changed that requirement. Any modified or removed existing assertion must be flagged and justified during independent review.
- No UI-metric or copy mirror tests:
  Do not write tautological tests that mirror hardcoded layout constants, spacing numbers, colors, or UI copy strings. Restrict automated tests strictly to external behavioral invariants: data persistence, migrations, crash and cancellation safety, C ABI layout, system clipboard and `UserDefaults.standard` isolation, and non-trivial logic regressions.

### No Ad-hoc Solutions
- Unless explicitly requested by the user, do not introduce one-off scripts, ad-hoc validation tools, temporary monkey-patches, or arbitrary regex scanners to bypass or plaster over architectural issues.
- Solve problems at their architectural root using the repository's established tools (Make, clang-format, Python test harness, Swift compiler, Jujutsu). Do not invent custom ad-hoc conventions or temporary band-aids.
- Always choose the proper, shipping-quality solution over shortcuts or crude substitutes, and keep code modular with focused files and clear boundaries.

## Interaction and Execution Principles

1. Read-only by default: Treat all questions, architecture discussions, root cause investigations, and reviews as read-only. Do not create, edit, or delete files in the workspace unless the user explicitly asks to implement changes or write code.
2. Grounded and verified: Never assume architecture, dependencies, or data flows without checking the code first. Verify numbers and metrics with actual runs internally rather than estimating or hand-calculating, and present only the clean, final findings without dumping raw inspection dumps or bookkeeping noise.
3. Drive to completion: When explicitly instructed to implement, complete all planned steps and run verification (`make lint`, `make test`, `make smoke`) before handing control back. Do not stop halfway through an agreed task just to report partial progress.
4. Direct-fix routing: Route bug reports and missing basic behaviors—including rhetorical questions such as "why can't X" or "why doesn't Y work"—directly to a write-enabled implementer to diagnose, fix, test, and commit, rather than inserting a standalone read-only research agent. Reserve standalone read-only research agents strictly for genuinely open architectural audits, complex unresolved design decisions, or end-of-wave independent reviews.
5. Natural language and documentation boundaries: Unless explicitly requested by the user, do not edit documentation files, READMEs, or add verbose explanatory comments. If code changes make existing documentation or README sections obsolete, explicitly report this in the response (e.g., `[Notice] README section X is now obsolete due to Y`) instead of modifying it unilaterally.
6. Concrete constraint reporting: If a genuine technical limitation exists, state it in one concrete factual sentence (e.g., `batch query is limited to 500 IDs due to parameter limits`), never as an abstract legal disclaimer.
7. Concise and objective communication: State facts and findings plainly. If a mistake is pointed out, acknowledge it in one sentence, correct it, and proceed. Avoid defensive apologies, performative self-criticisms, or unsolicited background lectures.

## Architecture Boundaries

The architecture maintains four key boundaries:

Window management
Chromium runs with --no-startup-window and never creates top-level NSWindow instances. It yields content views (WebContentsViewCocoa) to the client.

C ABI boundary
The boundary in sdk/include/riarc.h uses C ABI conventions: opaque 64-bit integer handles (ri_handle), versioned function tables, and plain structs. Client code does not include Chromium C++ headers or link Chromium symbols.

State and runtime decoupling
Sidebar items (pinned tabs, folders, favorites) exist independently of whether their backing web page is instantiated. Closing a pinned tab destroys its WebContents to free resources while retaining the sidebar entry. Navigating a pinned tab updates currentURL while preserving anchorURL.

Profile isolation
Profiles define the physical storage and security boundary for cookies, storage, and history. Spaces belong to a profile; spaces sharing a profile share authentication context, while switching profiles switches storage partitions.

## Version Control and Workspace Hygiene

This repository uses Jujutsu (jj) instead of Git.

### VCS Hygiene and Change Isolation
- Never leave a non-empty commit without a description (`jj describe -m "..."`).
- Before modifying any files, inspect `jj status --no-pager` and create a fresh described empty commit first (`jj new --no-pager -m "..."`) so edits never mix into existing dirty work or prior commits.
- After completing edits, if no further changes are pending in the working copy, finalize the commit by running `jj new --no-pager` to leave an empty `@` revision on top.
- Whenever rewriting history (including `rebase`, `describe` on existing commits, `squash`, `split`, or `metaedit`), follow `.agents/skills/jujutsu-vcs/SKILL.md` (`JJ_TIMESTAMP` and `jj metaedit --force-rewrite`) to preserve or adjust commit timestamps properly.
- Always pass `--no-pager` or set `TERM=dumb` when running `jj` commands in scripts or non-interactive shells to avoid hanging pagers.
- Review changes with `jj diff --git --no-pager` before completing tasks.

## Code Standards

Implementation split:
- Chromium SDK and bridge: Objective-C++ (.mm) and C++20.
- Native client: Swift, AppKit, and SwiftUI. Window and content stage hierarchies remain AppKit. Sidebar content uses SwiftUI through a persistent AppKit hosting view; sidebar presentation and resize handling remain AppKit.
- Automation and harness: Python 3.11+ and zsh/bash.

Safety and lifetimes:
- Never expose content::WebContents or internal Chromium pointers across the SDK boundary.
- Validate handles and monotonic generation tokens in callbacks to prevent delivery to closed tabs or profiles.
- SDK calls and client callbacks execute on the main UI thread. Disk and network I/O must not block the main thread.

Language requirement:
- All code, comments, docstrings, commit messages, and documentation must be in English.

Product name casing:
- The product name casing is always `RiArc` (never `Riarc`) in user-facing UI, application display names, `Info.plist`/`InfoPlist.strings`, Keychain service/account names (`"RiArc Safe Storage"` / `"RiArc"`), comments, and documentation. Preserve lowercase technical identifiers where standard (such as `com.riarc.browser`, `riarc://`, `sdk/include/riarc.h`, and the repository path `riarc`).

Formatting and indentation standards:
- C, C++, Objective-C, and Shell files MUST use real tabs (`\t`) with 4-column tab width. Soft tabs or 2-space indentation in C code are strictly forbidden.
- Python files use 4 spaces.
- JSON, YAML, and GN files use 2 spaces.
- Run `make format` to format C/C++/ObjC code using the repository `.clang-format`.
- Run `make lint` to verify formatting, language compliance, boundary rules, and unit tests before committing.
- Run `make help` to inspect all available engineering and verification targets.

## Documentation and Workflow Map

Read the repository documentation under `docs/` instead of guessing conventions or roadmap priorities:

- Documentation index and directory map: [docs/README.md](docs/README.md)
- Documentation standards, review rules, and writing style: [docs/guides/documentation.md](docs/guides/documentation.md)
- System architecture and engine hosting: [docs/architecture/overview.md](docs/architecture/overview.md) and [docs/architecture/engine-hosting.md](docs/architecture/engine-hosting.md)
- Normative product and C ABI contracts: [docs/specs/product-model.md](docs/specs/product-model.md) and [docs/specs/sdk-abi.md](docs/specs/sdk-abi.md)
- Decisions and active roadmap: [docs/decisions/README.md](docs/decisions/README.md) and [docs/plans/roadmap.md](docs/plans/roadmap.md)

Task-scoped procedures live in `.agents/skills/<name>/SKILL.md` (`orchestration`, `arc-fidelity`, `docs-authoring`, `engineering-workflow`, `code-verification`, `testing`, `benchmark-research`, `improve-instructions`, `jujutsu-vcs`).

- Main-thread coordinators must follow `.agents/skills/orchestration/SKILL.md` before reading repository files or delegating work.
- Client UI and interaction work must follow `.agents/skills/arc-fidelity/SKILL.md`.
- Implementation and verification work must follow `.agents/skills/engineering-workflow/SKILL.md` and `.agents/skills/code-verification/SKILL.md`, including live verification in `build/Riarc.app`.

## Documentation Standards

Documentation uses plain Markdown under `docs/` without a documentation site and must remain factual and aligned with the codebase:
- Follow [docs/guides/documentation.md](docs/guides/documentation.md) and `.agents/skills/docs-authoring/SKILL.md` when creating or updating documentation.
- State concrete capabilities, invariants, and verified limits plainly without legalistic hedging or filler buzzwords.
- Do not write personal diaries or transient debugging logs into architecture or specification documents.
- Only link to files and symbols that exist in the repository.
- Keep formatting plain: avoid ASCII art boxes, repetitive horizontal rules, and bold summary labels on every bullet.
- Never set `Reviewed: true`. Whenever an agent edits a page marked `Reviewed: true`, reset it to `Reviewed: false`.
- Update confirmed implementation facts, file paths, commands, and `Current State` entries in `docs/plans/` autonomously after implementation work. Ask the user before changing `docs/architecture/`, `docs/specs/`, `docs/decisions/`, `docs/rfcs/`, or roadmap direction.

## Quality Check

After any changes exceeding 2 files or 30 lines, explicitly verify:
1. Did the code follow general best practices and respect existing architecture boundaries?
2. Did I implicitly make any changes that the user did not request?
3. Did I strictly follow all instructions and constraints in AGENTS.md and related project guidelines?

State the verification result plainly upon task completion.
