---
name: code-verification
description: Repository verification procedure for code formatting, English-only compliance, C ABI source boundaries, Swift and Python tests, SDK smoke tests, and doc sync before concluding work. Activate before finishing any code, script, or documentation change.
---

# Code Verification

Run every applicable check from `/Users/alikia/Code/riarc` before concluding a task.

## 1. Verification Commands

Inspect `Makefile` targets (`make help`) and run the checks covering the files you modified:

- Format C, C++, and Objective-C changes:
  ```bash
  make format
  ```
- Run the core lint and test suite (formatting, English-only check, `samples`/`client` header boundary check, Python unit tests, and Swift layout tests):
  ```bash
  make lint
  ```
- Run quick checks for documentation-only or skill-only changes:
  ```bash
  make lang-check && make boundary-check
  ```
- Run client and SDK contract verification when modifying `sdk/`, `patches/`, or C ABI contracts (requires a built engine bundle):
  ```bash
  make client && make smoke
  ```
  When modifying Chromium patches or SDK sources, also verify incremental cleanliness per [Engine Hosting](../../../docs/architecture/engine-hosting.md) (`./scripts/build-sdk.sh --engine-only --no-package --verify-incremental`) and upgrade compatibility (`./scripts/verify-sdk-upgrade.sh`) when validating across engine versions.

## 2. Live App and Profile Verification

Automated unit tests, mocks, and fresh empty temporary directories alone do not sufficiently verify client UI, interaction, persistence, migration, or runtime changes:

- After building (`make client && make package`, plus `make sdk` when SDK sources or Chromium patches changed), launch the real packaged `build/Riarc.app` and verify every changed workflow live with real window, mouse, and keyboard input.
- When UI, chrome, theming, icons, or layout changed, capture screenshots of the live window and inspect them directly to verify geometry, states, and visual alignment against original macOS Arc.
- When persistence schemas, migrations, keychains, or profile state changed, verify against realistic or migrated profile data (such as existing SQLite databases upgraded in place) in addition to fresh empty profiles.
- Always terminate any background `Riarc` test instances when verification finishes so no stray processes remain running.

## 3. Check Rules

- Fix reported issues directly. Do not weaken `scripts/check-language.py`, `tests/source_boundary.py`, or `.clang-format` to pass checks.
- Never report `make smoke`, engine builds, or live app verification as passing if skipped due to missing local engine artifacts. State the exact commands executed and any preconditions not run.
- Use real tabs (`\t`, width 4) in C, C++, Objective-C, and Shell files, 4 spaces in Python, and 2 spaces in JSON, YAML, and GN.

## 4. Pre-Completion Check

1. Inspect `jj diff --git --no-pager` and `jj status --no-pager` to confirm no unrelated files or pre-existing dirty work were modified.
2. Confirm that any external behavior, command, or status changes are synced into `docs/` per `.agents/skills/docs-authoring/SKILL.md`, then re-run `make lang-check`.
3. Verify the Quality Check items in root `AGENTS.md`: boundary compliance, exact scope adherence, and zero unrequested edits.
