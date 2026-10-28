# SDK Testing & Kernel Upgrade Verification

This document specifies the automated contract testing harness and verification standards used to validate kernel upgrade resilience.

---

## 1. Upgrade Verification Pipeline (`scripts/verify-sdk-upgrade.sh`)

The primary quality gate of **riarc** is that upgrading Chromium must require **zero modifications** to client source code, client binaries, or test fixtures.

### Pipeline Execution Flow
```
                     [Baseline Source Engine: v155.0.8059.79]
                                     │
                                     ▼
                        Build Chromium + Client Dylib
                                     │
                                     ▼
                       Run Smoke Acceptance (Harness)
                                     │
                                     ▼
                     Freeze Client Dylib & Smoke Report
                                     │
                                     ▼
                     [Upgraded Source Engine: v155.0.8059.84]
                                     │
                                     ▼
                         Build Only Upgraded Engine
                                     │
                                     ▼
                    Run Cross-Version Acceptance (Harness)
                                     │
                   (Check zero source hash diff & exact byte match)
```

---

## 2. Test Harness Requirements (`tests/run_sdk_contract.py`)

The contract validator verifies the following assertions against a real running Chromium instance:

1. **Version Reporting**:
   - Engine must report its compiled Chromium version and revision string.
   - For dual-engine cross-version runs, both engines must report distinct version identifiers.
2. **Native View Attachment**:
   - The attached view must be an `NSView` instance (`is_nsview: true`).
   - The view must have a non-zero frame (`width > 0`, `height > 0`).
   - `is_hidden` must be `false` (validates that the Cocoa view hierarchy is unhidden on attach).
3. **Profile Isolation**:
   - Engine creates two distinct profiles (`profile_1` and `profile_2`).
   - Identical origin cookies and `localStorage` values written in `profile_1` must not be visible or accessible within `profile_2`.
   - Isolation state is verified across an engine cold restart.
4. **Navigation & Execution**:
   - Exercises forward/backward navigation and reload cycles.
   - Evaluates JavaScript in an isolated world and checks returned JSON results.
   - Handles popup creation while maintaining opener relationships.
5. **Client Immutability**:
   - Computes cryptographic SHA-256 hashes of client headers, Objective-C facade, sample client source, and Python test scripts.
   - Asserts that hashes before and after engine upgrades remain 100% identical.

---

## 3. Running Tests Manually

### Single-Engine Smoke Test
```bash
python3 tests/run_sdk_contract.py \
  --engine /path/to/Chromium.app/Contents/MacOS/Chromium \
  --riarc-client build/libRiarcSample.dylib \
  --riarc-test-report build/test-report.json
```

### Full Dual-Engine Cross-Version Acceptance
```bash
python3 tests/run_sdk_contract.py \
  --engine /path/to/EngineA.app/Contents/MacOS/Chromium \
  --engine /path/to/EngineB.app/Contents/MacOS/Chromium \
  --baseline build/baseline-smoke.json \
  --riarc-client build/frozen/libRiarcSample.dylib \
  --riarc-test-report build/upgrade-report.json
```
