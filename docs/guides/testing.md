# Testing and Upgrade Verification

This document specifies the contract testing harness and verification standards used to validate kernel upgrade resilience.

## Upgrade Verification Pipeline

The primary quality gate of riarc is that upgrading the underlying Chromium version requires zero modifications to client source code, client binaries, or test fixtures.

The verification pipeline executes the following stages:
1. Build the baseline Chromium engine and native client dylib.
2. Run smoke acceptance tests using the contract harness.
3. Freeze the client dylib and smoke report outside the working copy.
4. Apply SDK adapter modifications for the upgraded Chromium version.
5. Build only the upgraded Chromium engine.
6. Run cross-version acceptance tests comparing both engines against the frozen client and baseline report.
7. Assert that all client sources and the client binary have identical cryptographic hashes before and after the upgrade.

The pipeline is automated by `scripts/verify-sdk-upgrade.sh`.

## Test Harness Invariants (tests/run_sdk_contract.py)

The contract harness launches Chromium with the native client and asserts the following requirements:

Engine version reporting:
- The engine must report valid compiled Chromium version and revision identifiers.
- In dual-engine mode, both engines must report distinct version identifiers.

Native view attachment:
- The attached view must be an NSView instance (`is_nsview: true`).
- The view must have non-zero frame dimensions.
- The view must not be hidden (`is_hidden: false`), confirming that Cocoa visibility is synchronized with renderer visibility.

Profile isolation:
- Two distinct profiles are initialized.
- Cookies and localStorage values written in profile 1 must not be accessible in profile 2.
- Isolation must persist across engine restarts.

Navigation and script execution:
- Start, forward, back, and reload navigations must complete with status code 0.
- JavaScript evaluation in an isolated world must return valid document state without polluting the page script context.
- Popups must adopt their child WebContents while preserving opener relationships.

Client immutability:
- SHA-256 hashes of client headers, Objective-C facade, sample client source, and Python test scripts are computed before and after the run.
- Upgrades pass only if all client-side hashes remain identical.

## Execution

Run the automated cross-version upgrade pipeline:
```bash
./scripts/verify-sdk-upgrade.sh --help
```

Run single-engine smoke verification:
```bash
make smoke

# Or invoke the contract test harness directly:
python3 tests/run_sdk_contract.py \
	--engine 155.0.8059.84=build/Riarc.app/Contents/MacOS/Riarc \
	--client build/libRiarcSample.dylib \
	--source-root sdk/include \
	--source-root sdk/macos \
	--source-root samples \
	--source-root tests \
	--client-source-root samples/macos \
	--output build/smoke.json
```

Run dual-engine cross-version acceptance:
```bash
python3 tests/run_sdk_contract.py \
	--engine 155.0.8059.79=build/EngineA.app/Contents/MacOS/Riarc \
	--engine 155.0.8059.84=build/EngineB.app/Contents/MacOS/Riarc \
	--baseline build/baseline-smoke.json \
	--client build/libRiarcSample.dylib \
	--source-root sdk/include \
	--source-root sdk/macos \
	--source-root samples \
	--source-root tests \
	--client-source-root samples/macos \
	--output build/upgrade-report.json
```

## Testing Principles

Tests guard externally visible behavior and provide a safety net for future refactorings, not to inflate coverage metrics or take snapshots of internal implementations:

- Test public behavior, not implementation details:
  Tests must interact exclusively through public APIs, SDK entry points, or protocol interfaces, asserting on returned values, final persistence states, or emitted domain events. Do not mock private methods, assert on internal execution paths, or inspect temporary variable state. When internal logic is rewritten without altering external behavior, the tests must continue to pass without change.
- Deterministic and zero-flakiness:
  Do not rely on fragile real-time timeouts (such as arbitrary millisecond sleeps) or uncoordinated network races. Use virtual clocks or explicit synchronization for time-dependent logic. Every test must be self-contained and idempotent, never relying on execution order or residual database state from preceding cases.
- Meaningful business contracts:
  Test descriptions must clearly describe the scenario and expected outcome, acting as readable specifications of system behavior. Do not write tautological assertions that only re-verify compiler types, and do not introduce ad-hoc test suites or arbitrary AST/regex scanners masquerading as architectural tests.

