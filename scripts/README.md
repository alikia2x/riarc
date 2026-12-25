# Build and Automation Scripts

Automation, toolchain bootstrap, packaging, update-feed generation, and validation scripts for the RiArc repository live in this directory.

## Operational Taxonomy

Scripts are grouped by lifecycle phase and audience.

### 1. Developer Entry Points

Primary commands invoked by developers and root `Makefile` targets:

- `run.sh`: Builds the Swift client, conditionally refreshes `build/Riarc.app` when an engine bundle is available, and launches the browser. Backs `make run`.
- `build-client.sh`: Compiles client Swift sources into `build/RiArc` (executable) and `build/libRiarc.dylib` (contract harness library), or builds `build/riarc-layout-tests` with `--tests`. Supports `--debug` (default incremental batched object cache under `build/.swift-cache`), `--release` (clean whole-module optimization with `.dSYM`), `--app-only`, `--dylib-only`, `--clean`, `--jobs N`, `--deployment-target`, and `--arch`. Backs `make client`.
- `package-app.sh`: Rebuilds `build/RiArc` when stale relative to `Chromium Framework`, `sdk/include/riarc.h`, or Swift sources, then repackages the built Chromium host bundle as `build/Riarc.app` with RiArc bundle identifiers, display names, entitlements, icon, inside-out code signatures, and optional notarization. Supports explicit dev (`RIARC_SIGN_MODE=dev`, reading `config/local.env` when present) and release (`RIARC_SIGN_MODE=release` or `RIARC_RELEASE=1`) signing modes, `--clean`, `--if-needed`, `--notarize` / `--notary-profile` / `--notary-keychain` / `--spctl`, version overrides (`--app-version` / `RIARC_APP_VERSION`, `--bundle-version` / `RIARC_BUNDLE_VERSION`), and opt-in software update configuration (`--update-feed-url` / `RIARC_UPDATE_FEED_URL` writing `SUFeedURL`, and `--update-public-key` / `RIARC_UPDATE_PUBLIC_KEY` writing `SUPublicEDKey`). Backs `make package`.
- `build-sdk.sh`: Top-level orchestrator that verifies the Chromium source pin (default `159.0.8154.113`), prepares host tools, applies reviewed patches and the SDK overlay, provisions the hermetic macOS SDK, runs GN and Ninja (or `--plan` dry-run, `--verify-incremental`), and packages `build/Riarc.app` unless `--no-package` is set. Backs `make sdk`.

### 2. Release and Software Update Packaging

Tools for publishing signed RiArc updates consumed by `client/macos/Updates/`:

- `generate-appcast.py`: Generates a new Sparkle-compatible RSS/appcast XML feed or prepends a release item to an `--existing` feed. Computes archive SHA-256 and byte size, validates `https://` download URLs, records `chromium-version`, `--min-system-version`, `--channel`, and `--release-notes` / `--release-notes-file`, and attaches an Ed25519 signature either pre-computed (`--ed-signature`) or signed directly via `openssl` (`--ed-private-key`).

### 3. Upstream Engine Provisioning

Preparation of verified official Chromium archives (including the `159.0.8154.113` pin in `config/chromium-versions.json`) without Git submodule overhead:

- `prepare-source.sh`: Verifies the official archive source pin, invokes `install-pinned-tools.py`, fetches Chromium-pinned clang and `objdump`, and bootstraps GN from the source archive.
- `ensure-hermetic-sdk.sh`: Snapshots the active macOS SDK to `engine/sdk/MacOSX.sdk` and records pinned SDK and Xcode metadata in `engine/sdk/riarc-sdk-metadata.json` (pass `--force` to refresh).
- `macos_sdk.py`: Resolves a valid installed macOS SDK independent of stale shell `SDKROOT` environment state. Used by client, sample, and SDK scripts via `--exec`.
- `install-pinned-tools.py`: Downloads and verifies pinned macOS-arm64 Node, Rust `rustLibclang`, ANGLE Metal resources, Dawn Go toolchain, CPython3, TypeScript, esbuild, and Rust toolchain matching `config/toolchain.json` and `config/chromium-versions.json`.
- `verify-source.py`: Cryptographically verifies source trees against `config/chromium-versions.json`.
- `stamp-source.py`: Records SHA-256 provenance in `.riarc-source.json` upon archive extraction.

### 4. SDK Overlay and Patch Management

Deterministic application of the modular C ABI adapter and reviewed upstream patches:

- `apply-patches.sh`: Syncs the SDK overlay and applies reviewed unified diffs from `patches/chromium/<version>/` to upstream Chromium source trees with forward and reverse dry-run validation.
- `apply-sdk-overlay.sh`: Syncs `sdk/` into `src/riarc/sdk/` using checksummed `rsync`.

### 5. Kernel Upgrade Verification

Incremental Chromium milestone upgrades (such as M155 to M159) and cross-version ABI immutability verification:

- `upgrade-source.sh`: Incrementally synchronizes a verified archive-backed Chromium source tree (`--source`) from a staged archive (`--staging`, `--version`) while preserving `out/`, downloaded host toolchains, and the `riarc/` SDK overlay so Ninja can reuse valid outputs.
- `verify-sdk-upgrade.sh`: Builds two pinned Chromium versions (`--from` and `--to`), freezes the native sample client binary, and runs `tests/run_sdk_contract.py` against both engines to verify client and ABI immutability.

### 6. Repository Linters and Auxiliary Tools

Code quality and reference-browser capture utilities:

- `check-language.py`: Enforces zero non-English characters across tracked source and documentation files. Backs `make lang-check`.
- `archive-arc.sh`: Captures local Arc browser metadata, SQLite schemas, and configuration files for behavioral analysis. Backs `make archive-arc`.

## Invocation Flow

The user-facing `Makefile` targets invoke scripts in this order:

- `make client` calls `scripts/build-client.sh` to compile `build/libRiarc.dylib` and `build/RiArc` incrementally without invoking GN or Ninja.
- `make package` calls `scripts/package-app.sh` to repackage and sign `build/Riarc.app` from an existing engine build.
- `make run` calls `scripts/run.sh`, which runs `scripts/build-client.sh`, refreshes `build/Riarc.app` via `scripts/package-app.sh` when a local engine bundle exists, and launches the browser.
- `make sdk` calls `scripts/build-sdk.sh --engine-only`, which runs `scripts/prepare-source.sh`, `scripts/apply-patches.sh`, `scripts/ensure-hermetic-sdk.sh`, `gn gen` (only when `args.gn` changes), Ninja `chrome`, and `scripts/package-app.sh`. Pass `--plan` to inspect Ninja's plan without compiling, and `--verify-incremental` to confirm zero pending actions after completion.
- `make smoke` builds `build/libRiarcSample.dylib`, packages an ad-hoc `build/RiarcSmoke.app`, and runs `tests/run_sdk_contract.py`.
