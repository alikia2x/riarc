---
name: testing
description: Guide for writing, reviewing, and refactoring automated tests in RiArc (Python contract and validator tests, Swift layout and state tests, and SDK smoke tests). Activate when adding tests, fixing flaky tests, or auditing test quality.
---

# Writing Automated Tests

Tests in RiArc verify public contracts, layout invariants, and engine upgrade compatibility. Follow [Testing and Upgrade Verification](../../../docs/guides/testing.md) and the testing rules in root `AGENTS.md`.

## 1. Failure Modes to Avoid

Reject these five patterns when writing or reviewing tests:

- **Trivial smoke checks**: Calling initializers or rendering views solely to confirm they do not crash, or checking compiler-enforced types and default values.
- **Internal implementation coupling**: Asserting on private helpers, internal array positions, or temporary variables that break during valid refactors.
- **Brittle mocks**: Mocking internal Swift coordinators or C++ adapter internals so tests verify mock call sequences instead of real contract behavior.
- **Real-time flakiness**: Depending on arbitrary `sleep()` timeouts or uncoordinated async races instead of explicit callbacks, synchronization points, or virtual clocks.
- **Ad-hoc scanners**: Adding one-off AST or regex scripts outside existing repository boundary validators.

## 2. Designing Tests

1. Identify the observable behavior or invariant being protected, such as handle invalidation, monotonic epoch filtering, layout bounds, SQLite recovery, or header boundary isolation.
2. Exercise public boundaries directly:
   - Test `ri_api_v2` contracts and cross-engine isolation in `tests/run_sdk_contract.py` and `tests/test_contract_validator.py`.
   - Test Swift coordinator and layout contracts in `tests/macos/LayoutTests.swift` via `make test`.
   - Test build and patch tooling deterministically in `tests/test_*.py`.
3. Keep every test self-contained by creating and cleaning up temporary directories, profiles, and databases without relying on execution order or user profile state.

## 3. Post-Write Check

- Confirm the test fails with a clear message if the protected behavior breaks.
- Confirm the test continues to pass without edits if internal implementation details change while public behavior stays identical.
- Run `make test` (or `make lint`) after your final edit and verify all cases pass.
