# RiArc

RiArc is a native macOS browser engineered to replicate and evolve the Arc browser workflow. It embeds a custom Chromium SDK through a versioned C ABI, with an independent AppKit and Swift client owning the window hierarchy, animations, and workspace state.

## Core Principles

- Inversion of control: Chromium runs strictly as a headless rendering and browser services engine using --no-startup-window. Window management, command palettes, and sidebar interactions belong to the native macOS client.
- Decoupled data architecture: Spaces, profiles, pinned tabs, and folders are durable records stored in SQLite. Chromium web contents are runtime attachments lazily instantiated on demand.
- Immersive native UI: ProMotion (120Hz) animations, non-reflow compact sidebar overlays, borderless rounded stage, and centered Command Bar (Cmd+T and Cmd+L).
- Kernel upgrade resilience: Upgrades to the underlying Chromium version require adaptations strictly inside the SDK adapter. Client code and contract test harnesses remain unmodified.

## Architecture

The project is structured across three layers:
1. Native Client (AppKit/Swift): Owns NSWindow, sidebar, tabs, space organization, and command routing.
2. RiArc SDK Adapter (Objective-C++): Translates the C ABI (sdk/include/riarc.h) to Chromium internals.
3. Chromium Core: Provides ProfileManager, network stack, GPU process, and sandboxed renderers.

## Quickstart

Prerequisites:
- macOS 14.0+ (Apple Silicon)
- Python 3.11+
- Ninja and Clang (Xcode Command Line Tools)
- Jujutsu (jj) for version control

Run contract validation harness:
```bash
# Run automated cross-version upgrade acceptance pipeline
./scripts/verify-sdk-upgrade.sh --help

# Run contract harness against an existing Chromium build
python3 tests/run_sdk_contract.py \
  --engine /path/to/Chromium.app/Contents/MacOS/Chromium \
  --riarc-client build/libRiarcSample.dylib \
  --riarc-test-report build/smoke.json
```

## Documentation

- [Architecture](docs/architecture.md): Inversion of control host, C ABI, and Chromium integration details.
- [Product Specification](docs/spec-product.md): Arc workflow specifications, state machine, and interaction models.
- [SDK Specification](docs/spec-sdk.md): C ABI function table, events, and API version evolution.
- [Reverse Engineering](docs/reverse-engineering.md): Arc preservation, schema analysis (StorableSidebar.json), and REA workflows.
- [Testing and Upgrades](docs/testing.md): Cross-version acceptance pipeline, smoke criteria, and verification scripts.
- [SDK Developer Guide](sdk/README.md): Compiling and embedding the SDK within Chromium GN targets.
- [Contract Harness Guide](tests/README.md): Running contract tests and inspecting JSON event traces.

## Native client

Build and launch the browser with a single command:

```sh
make run
```

This compiles the Swift client to `build/libRiarc.dylib`, locates the built Chromium SDK host, and launches the native browser window. You can also specify an engine binary explicitly:

```sh
RIARC_CHROMIUM=/path/to/Chromium.app/Contents/MacOS/Chromium make run
```

The client uses SDK ABI v2. Command-S toggles the sidebar, Command-T opens a
new-tab input, Command-L edits the active address, Command-W closes the active
tab, and Command-R reloads it. The sidebar can be resized by dragging its right
edge. Tabs in this initial client are kept for the current session only.
