# Chromium Engine Architecture & Directory Conventions

This document defines the repository standards for hosting, compiling, and running the custom Chromium SDK host.

## Directory Layout

The Chromium source tree, build outputs, and toolchains reside under `engine/` at the root of the repository. This directory is strictly ignored by version control (`.gitignore`):

```text
riarc/
├── client/                     # Native AppKit & Swift browser shell
├── sdk/                        # C ABI definitions (include/riarc.h) and adapter sources
├── scripts/                    # Automation and toolchain scripts
├── engine/                     # Gitignored Chromium workspace
│   ├── depot_tools/            # Google depot_tools (gn, ninja, cipd)
│   ├── cache/                  # Downloaded tarball archives and tool caches
│   ├── versions/               # Source trees partitioned by version milestone
│   │   ├── 155.0.8059.79/src/  # Same-milestone upgrade baseline
│   │   └── 155.0.8059.84/src/  # Security-patched release (default)
│   │       └── out/Riarc/      # Built Chromium.app bundle
│   └── current -> versions/155.0.8059.84  # Active engine symlink
```

## Host Resolution Order

When launching the browser (`make run` or `scripts/run.sh`), the host is discovered in the following order:

1. Explicit Environment Variable: `RIARC_CHROMIUM` (passed in shell or via `.riarc.env`).
2. Packaged Application: `$repo/build/Riarc.app/Contents/MacOS/Riarc`.
3. Canonical Engine Workspace: `$repo/engine/current/src/out/Riarc/Chromium.app`.
4. Repository Build Output: `$repo/build/Chromium.app`.
5. System Application: `/Applications/Chromium.app`.

If no binary is found, `scripts/run.sh` displays the missing paths and instructions for linking or configuring the host.

## Local Configuration (.riarc.env)

Developers can set persistent local overrides in a `.riarc.env` file in the repository root (gitignored):

```sh
# .riarc.env
export RIARC_CHROMIUM="$HOME/custom/Riarc.app/Contents/MacOS/Riarc"
export RIARC_BUILD_JOBS=8
```

## Compilation Workflow

Two build loops keep client iteration fast while keeping engine builds incremental:

1. Swift client changes (`client/macos/**`):

```sh
# Rebuild build/RiArc and build/libRiarc.dylib against the existing engine framework
make client

# Or rebuild, refresh build/Riarc.app when a local engine bundle exists, and launch
make run
```

2. Chromium SDK or upstream patch changes (`sdk/chromium/**`, `sdk/include/**`, `patches/chromium/**`):

```sh
# Preview Ninja's build plan without compiling
./scripts/build-sdk.sh --engine-only --plan

# Compile chrome, verify zero remaining Ninja actions, then run smoke tests
./scripts/build-sdk.sh --engine-only --no-package --verify-incremental
make client
make smoke

# Or run the combined engine + packaging target directly
make sdk
```

`scripts/build-sdk.sh` verifies source tree hashes against `config/chromium-versions.json`, applies the SDK source overlay and the reviewed Chromium patches, ensures the hermetic macOS SDK snapshot exists, generates Ninja build rules only when `args.gn` changes, compiles the `chrome` target to `out/Riarc`, and repackages `build/Riarc.app` unless `--no-package` is passed. Concurrency defaults to host `hw.ncpu` and can be overridden with `RIARC_BUILD_JOBS` or `--jobs`.

### Hermetic macOS SDK Isolation

`scripts/ensure-hermetic-sdk.sh` snapshots the active macOS SDK into `engine/sdk/MacOSX.sdk` and records the snapshot's SDK and Xcode metadata (`sdkVersion`, `sdkBuildVersion`, `xcodeVersion`, `xcodeBuild`, `machineOSBuild`, and toolchain paths) in `engine/sdk/riarc-sdk-metadata.json`. `scripts/build-sdk.sh` exports `RIARC_HERMETIC_SDK_PATH`, symlinks `out/Riarc/sdk/MacOSX.sdk` to that snapshot, removes dangling legacy symlinks in `out/Riarc/sdk/xcode_links/`, and pins `mac_sdk_path = "//out/Riarc/sdk/MacOSX.sdk"` in `args.gn`.

With `0007-hermetic-mac-sdk.patch`, Chromium's `sdk_info.py` and `find_sdk.py` read macOS SDK and Xcode metadata from the snapshot and `riarc-sdk-metadata.json` instead of querying host `xcodebuild`, `xcrun`, or `sw_vers`. Subsequent host macOS or Xcode updates do not alter `CR_XCODE_BUILD` or invalidate `.ninja_deps`. Run `./scripts/ensure-hermetic-sdk.sh --force` only when intentionally adopting a newer macOS SDK.

The default source is `engine/current/src`, and the default depot tools directory is `engine/depot_tools`. `RIARC_CHROMIUM_SRC`, `DEPOT_TOOLS_DIR`, and `RIARC_NINJA_BIN` select explicit alternatives. Canonical version workspaces and external source trees use the same source-pin validation.

Ninja owns compilation, response files, framework linking, bundle assembly, signing, and incremental metadata. Preserve the entire `out/Riarc` directory, including `.ninja_log` and `.ninja_deps`, when moving an engine workspace. Object files alone do not provide the command hashes needed to establish that they are current. An incomplete build directory must complete a normal `chrome` build; command records must not be synthesized from existing objects.

Overlay synchronization and patches preserve unchanged files. `--verify-incremental` checks that a dry run after the completed build reports no pending actions. A client-only build does not update the SDK implementation embedded in Chromium.

## Upstream Source Modifications

Upstream Chromium files change only through reviewed patches under `patches/chromium/<version>/`; see `patches/chromium/README.md` for the review rules and the patch inventory. `scripts/apply-patches.sh` applies the overlay and the patch set, rejects partially applied patches, and records the applied set in `.riarc-patches.json` inside the source tree. Text substitution inside build scripts is not an accepted mechanism: it silently rewrites whatever the anchor happens to match after an upstream formatting change.

`sdk/chromium/**` sources are copied into `src/riarc/sdk/` by `scripts/apply-sdk-overlay.sh` and require no upstream patch. Only the browser-host integration points listed in the patch README touch upstream files.

## Application Bundle

`scripts/package-app.sh` clones the engine build and rewrites the outer bundle only: executable name, `CFBundleIdentifier`, display name, icon, and captured updater keys. When using the default `build/RiArc` binary, it automatically rebuilds the Swift client if `Chromium Framework`, `sdk/include/riarc.h`, or any `client/macos/**/*.swift` file is newer. Chromium Framework, its helper processes, and their signatures remain untouched, so the rendering host is unchanged while macOS attributes windows, Dock presence, the menu bar, privacy prompts, and code signing to Riarc.

Packaging is a copy stage; `make package` re-packages an existing engine build without recompiling. The bundle is re-signed ad hoc because the Info.plist is part of the signature.
