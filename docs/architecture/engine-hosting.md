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

Building the SDK into the active Chromium source tree and packaging the application bundle:

```sh
# Build using the active engine workspace, then package build/Riarc.app
./scripts/build-sdk.sh --engine-only --jobs 8 --verify-incremental

# Equivalent to the engine and packaging stages of the command above
make sdk
```

The script verifies source tree hashes against `config/chromium-versions.json`, applies the SDK source overlay and the reviewed Chromium patches, generates Ninja build rules with `config/args.gn`, compiles the `chrome` target to `out/Riarc`, and repackages the result as `build/Riarc.app`.

The default source is `engine/current/src`, and the default depot tools directory is `engine/depot_tools`. `RIARC_CHROMIUM_SRC`, `DEPOT_TOOLS_DIR`, and `RIARC_NINJA_BIN` select explicit alternatives. Canonical version workspaces and external source trees use the same source-pin validation.

Ninja owns compilation, response files, framework linking, bundle assembly, signing, and incremental metadata. Preserve the entire `out/Riarc` directory, including `.ninja_log` and `.ninja_deps`, when moving an engine workspace. Object files alone do not provide the command hashes needed to establish that they are current. An incomplete build directory must complete a normal `chrome` build; command records must not be synthesized from existing objects.

Overlay synchronization and patches preserve unchanged files. `--verify-incremental` checks that a dry run after the completed build reports no pending actions. A client-only build does not update the SDK implementation embedded in Chromium.

## Upstream Source Modifications

Upstream Chromium files change only through reviewed patches under `patches/chromium/<version>/`; see `patches/chromium/README.md` for the review rules and the patch inventory. `scripts/apply-patches.sh` applies the overlay and the patch set, rejects partially applied patches, and records the applied set in `.riarc-patches.json` inside the source tree. Text substitution inside build scripts is not an accepted mechanism: it silently rewrites whatever the anchor happens to match after an upstream formatting change.

`sdk/chromium/**` sources are copied into `src/riarc/sdk/` by `scripts/apply-sdk-overlay.sh` and require no upstream patch. Only the browser-host integration points listed in the patch README touch upstream files.

## Application Bundle

`scripts/package-app.sh` clones the engine build and rewrites the outer bundle only: executable name, `CFBundleIdentifier`, display name, icon, and captured updater keys. Chromium Framework, its helper processes, and their signatures remain untouched, so the rendering host is unchanged while macOS attributes windows, Dock presence, the menu bar, privacy prompts, and code signing to Riarc.

Packaging is a copy stage; `make package` re-packages an existing engine build without recompiling. The bundle is re-signed ad hoc because the Info.plist is part of the signature.
