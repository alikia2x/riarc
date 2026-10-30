# Build and Automation Scripts

This directory houses the automation, toolchain bootstrap, packaging, and validation scripts for the riarc repository.

## Operational Taxonomy

Scripts are grouped by lifecycle phase and audience:

### 1. Developer Entry Points
Primary commands invoked by developers and root `Makefile` targets:

- `run.sh`: Builds the Swift client dylib and launches the packaged browser application (`build/Riarc.app`). Backs `make run`.
- `build-client.sh`: Compiles client Swift sources into `build/libRiarc.dylib`. Backs `make client`.
- `package-app.sh`: Repackages the built Chromium host bundle as `build/Riarc.app` with custom bundle identifier, executable name, and code signature. Backs `make package`.
- `build-sdk.sh`: Top-level orchestrator that prepares source trees, applies patches, executes Ninja, and packages `build/Riarc.app`. Backs `make sdk`.

### 2. Upstream Engine Provisioning
Automated preparation of verified official Chromium archives without Git submodule overhead:

- `prepare-source.sh`: Validates official archive source hashes, installs pinned host tools, and bootstraps the pinned GN binary.
- `install-pinned-tools.py`: Downloads and verifies pinned macOS-arm64 clang, Rust, Node, TypeScript, and esbuild binaries.
- `verify-source.py`: Cryptographically verifies source trees against `config/chromium-versions.json`.
- `stamp-source.py`: Records SHA256 provenance in `.riarc-source.json` upon archive extraction.

### 3. SDK Overlay and Patch Management
Deterministic application of the custom C ABI adapter and minimal upstream modifications:

- `apply-patches.sh`: Applies reviewed unified diffs from `patches/chromium/<version>/` to upstream Chromium source trees with forward and reverse dry-run validation.
- `apply-sdk-overlay.sh`: Syncs `sdk/` into `src/riarc/sdk/` using rsync checksumming.

### 4. Kernel Upgrade Verification
Automated cross-milestone regression and immutability verification:

- `upgrade-source.sh`: Incrementally synchronizes an active engine workspace to a new Chromium version archive while preserving Ninja state.
- `verify-sdk-upgrade.sh`: Orchestrates dual-engine compilation and dual-version contract validation against frozen client baselines.

### 5. Repository Linters and Auxiliary Tools
Code quality and reverse-engineering utilities:

- `check-language.py`: Enforces zero non-English characters across tracked files. Backs `make lang-check`.
- `archive-arc.sh`: Captures local Arc browser metadata, SQLite schemas, and configuration files for behavioral analysis. Backs `make archive-arc`.

## Invocation Flow

The user-facing make targets invoke scripts in this order:

- make run calls scripts/run.sh, which runs scripts/build-client.sh and executes build/Riarc.app.
- make sdk calls scripts/build-sdk.sh, which runs scripts/prepare-source.sh (source verification and pinned tools), scripts/apply-patches.sh (overlay sync and patch application), gn gen and ninja, followed by scripts/package-app.sh.
