---
name: testing
description: Guide for writing, reviewing, and refactoring automated tests in RiArc (Python contract and validator tests, Swift layout and state tests, and SDK smoke tests). Activate when adding tests, fixing flaky tests, or auditing test quality.
---

# Writing Automated Tests

Tests in RiArc verify public contracts, layout invariants, and engine upgrade compatibility. Follow [Testing and Upgrade Verification](../../../docs/guides/testing.md) and the testing rules in root `AGENTS.md`.

## 1. Failure Modes to Avoid

Reject these patterns when writing or reviewing tests:

- **Mutating existing test assertions to fit a code edit**: Modifying, weakening, or deleting an existing test assertion simply to make a code change pass. If an existing test fails after a code edit, treat the code edit as a regression unless the user explicitly changed that requirement; flag and justify any modified or removed existing assertion during independent review.
- **UI-metric and copy mirror tests**: Writing tautological tests that mirror hardcoded layout constants, spacing numbers, colors, or UI copy strings.
- **Unit-testing visual quality**: Asserting layout numbers or styling constants in unit tests as a substitute for visual inspection. Automated unit tests cannot verify visual quality or Arc fidelity.
- **Trivial smoke checks**: Calling initializers or rendering views solely to confirm they do not crash, or checking compiler-enforced types and default values.
- **Internal implementation coupling**: Asserting on private helpers, internal array positions, or temporary variables that break during valid refactors.
- **Brittle mocks**: Mocking internal Swift coordinators or C++ adapter internals so tests verify mock call sequences instead of real contract behavior.
- **Real-time flakiness**: Depending on arbitrary `sleep()` timeouts or uncoordinated async races instead of explicit callbacks, synchronization points, or virtual clocks.
- **Ad-hoc scanners**: Adding one-off AST or regex scripts outside existing repository boundary validators.

## 2. Designing Tests

1. Restrict automated tests strictly to external behavioral invariants: data persistence, migrations, crash and cancellation safety, C ABI layout (including handle invalidation and monotonic epoch filtering), system clipboard and `UserDefaults.standard` isolation, and non-trivial logic regressions.
2. Exercise public boundaries directly:
   - Test `ri_api_v2` contracts and cross-engine isolation in `tests/run_sdk_contract.py` and `tests/test_contract_validator.py`.
   - Test Swift coordinator and state contracts in `tests/macos/LayoutTests.swift` via `make test`.
   - Test build and patch tooling deterministically in `tests/test_*.py`.
3. Keep every test self-contained by creating and cleaning up temporary directories, profiles, and databases, and isolating system clipboard and `UserDefaults.standard` access without relying on execution order or host user state.
4. For UI, layout, and icon changes, verify rendered output visually against original Arc reference screenshots (for example, headless offscreen 2x Retina PNGs inspected directly via `read_file` when running headless, or live app verification) rather than asserting layout numbers in unit tests.

## 3. Post-Write Check

- Confirm the test fails with a clear message if the protected behavior breaks.
- Confirm the test continues to pass without edits if internal implementation details change while public behavior stays identical.
- Confirm no existing test assertions were modified or removed simply to make a code edit pass; if an explicit requirement change required updating an existing assertion, flag and justify it for independent review.
- Run `make test` (or `make lint`) after your final edit and verify all cases pass.
