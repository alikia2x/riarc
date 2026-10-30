# Chromium SDK Contract Test Harness

This directory contains the test harness that validates the SDK's C ABI contract, lifecycle invariants, profile isolation, and cross-version upgrade immutability.

## Architecture

- `run_sdk_contract.py`: The test runner. Launches Chromium with the native client dylib, serves deterministic web fixtures on an ephemeral local HTTP port, and validates the generated JSON event report.
- `contract_fixture.py`: Local HTTP fixture server delivering test pages for navigation, title updates, cookies, `localStorage`, script execution, and popups.
- `source_boundary.py`: Scans native client sources to verify that no direct Chromium internal headers are included.
- `test_contract_validator.py`: Unit test suite ensuring the validator correctly rejects non-conforming or corrupted event reports.

## Verification Criteria

Each test run verifies:
1. Engine Version Manifest: The engine reports valid `engine_version` and `engine_revision` identifiers.
2. Native View Attachment: The attached view is an active, unhidden `NSView` (`is_nsview: true`, positive frame, `is_hidden: false`).
3. Profile Isolation: Two distinct profiles are initialized. Cookies and storage written in one profile are completely inaccessible from the other, verified across engine restarts.
4. Navigation & Scripting: Start, next, back, and forward navigations complete with status code 0. JavaScript evaluation returns expected JSON document properties.
5. Opener-Preserving Popups: Child popup views adopt their original `WebContents` and report their parent opener handle.
6. Clean Teardown: All tabs and profiles close cleanly. Post-closure callbacks are strictly dropped.
7. Source & Binary Immutability: Cryptographic hashes of client headers, Objective-C facade, and test sources remain identical before and after engine upgrades.
8. Favicon Delivery: Hosts advertising `RI_CAP_FAVICON` deliver the fixture favicon as a valid PNG to the attached tab. Native decoding succeeds, payload sizes match, and favicon callbacks stop after tab closure.

## Running the Harness

### Run Automated Upgrade Pipeline
```bash
# Builds both engines and performs dual-engine verification
./scripts/verify-sdk-upgrade.sh --help
```

### Run Single-Engine Smoke Test
```bash
make smoke

# Or run directly via python3:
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

### Run Cross-Version Acceptance (Dual-Engine Mode)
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

## ABI v2 contract smoke test

Run `make sample` to build the native sample client (`build/libRiarcSample.dylib`)
against the v2 function table. Use `build/libRiarcSample.dylib` as `--client`
with `run_sdk_contract.py`. The sample, Objective-C facade, metadata checks,
and frozen upgrade baseline all require ABI v2. No compatibility adapter is used.
