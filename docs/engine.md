# Chromium Engine Architecture & Directory Conventions

This document defines the repository standards for hosting, compiling, and running the custom Chromium SDK host.

## Directory Layout

The Chromium source tree, build outputs, and toolchains reside under `engine/` at the root of the repository. This directory is strictly ignored by version control (`.gitignore`):

```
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

When launching the browser (`make run` or `scripts/run.sh`), the engine is discovered in the following order:

1. **Explicit Environment Variable**: `RIARC_CHROMIUM` (passed in shell or via `.riarc.env`).
2. **Canonical Engine Workspace**: `$repo/engine/current/src/out/Riarc/Chromium.app`.
3. **Repository Build Output**: `$repo/build/Chromium.app`.
4. **System Application**: `/Applications/Chromium.app`.

If no binary is found, `scripts/run.sh` displays the missing paths and instructions for linking or configuring the host.

## Local Configuration (`.riarc.env`)

Developers can set persistent local overrides in a `.riarc.env` file in the repository root (gitignored):

```sh
# .riarc.env
export RIARC_CHROMIUM="$HOME/custom/Chromium.app/Contents/MacOS/Chromium"
export RIARC_BUILD_JOBS=8
```

## Compilation Workflow

Building the SDK into the active Chromium source tree:

```sh
# Build using the active engine workspace
./scripts/build-sdk.sh --source "$PWD/engine/current/src" --jobs 8
```

The script verifies source tree hashes against `config/chromium-versions.json`, applies SDK overlay hooks into `chrome/browser`, generates Ninja build rules with `config/args.gn`, and compiles the `chrome` target to `out/Riarc`.
