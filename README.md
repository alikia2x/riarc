# riarc

A native macOS browser engineered to replicate and evolve the Arc browser workflow.

**riarc** embeds a custom Chromium SDK via a clean, versioned C ABI, with an independent native AppKit/Swift client owning the window hierarchy, animations, and workspace state.

---

## Key Pillars

* **Inversion of Control (ADK Pattern)**: Chromium runs strictly as a headless rendering and browser services engine (`--no-startup-window`). All window management, command palettes, and sidebar interactions belong to the native macOS client.
* **Decoupled Data Architecture**: Spaces, Profiles, Pinned Tabs, and Folders are durable records stored in SQLite. Chromium web pages (`WebContents`) are ephemeral runtime attachments lazily instantiated on demand.
* **Immersive Native UI**: Full ProMotion (120Hz) fluid interactions, non-reflow compact sidebar overlays, borderless rounded stage, and centered Command Bar (`Cmd+T` / `Cmd+L`).
* **Kernel Upgrade Resilience**: Upgrading the underlying Chromium version requires adaptations strictly inside the SDK adapter. The native client code and contract test harness remain completely unmodified.

---

## Architectural Topology

```
               ┌────────────────────────────────────────┐
               │         AppKit Native Client           │
               │   Spaces / Pins / Sidebar / Animation  │
               └───────────────────┬────────────────────┘
                                   │ C ABI (sdk/include/riarc.h)
               ┌───────────────────▼────────────────────┐
               │          Riarc Chromium SDK            │
               │   (ri_sdk.mm / WebContents Adapter)    │
               └───────────────────┬────────────────────┘
                                   │
               ┌───────────────────▼────────────────────┐
               │             Chromium Core              │
               │   (ProfileManager / Network / GPU)     │
               └────────────────────────────────────────┘
```

---

## Quickstart

### Prerequisites
* macOS 14.0+ (Apple Silicon)
* Python 3.11+
* Ninja, Clang (Xcode Command Line Tools)

### Run Contract Validation Harness
```bash
# Run automated cross-version upgrade acceptance pipeline
./scripts/verify-sdk-upgrade.sh --help

# Run contract harness against an existing Chromium build
python3 tests/run_sdk_contract.py \
  --engine /path/to/Chromium.app/Contents/MacOS/Chromium \
  --riarc-client build/libRiarcSample.dylib \
  --riarc-test-report build/smoke.json
```

---

## Documentation Index

* **[AGENTS.md](AGENTS.md)**: Contributor playbook, architectural boundaries, coding and documentation standards.
* **[Architecture](docs/architecture.md)**: Deep dive into the inversion of control host, C ABI, and Chromium integration.
* **[Product Specification](docs/spec-product.md)**: Arc workflow specifications, state machine, and interaction models.
* **[SDK Specification](docs/spec-sdk.md)**: C ABI function table, events, and API version evolution.
* **[Reverse Engineering](docs/reverse-engineering.md)**: Arc preservation, schema analysis (`StorableSidebar.json`), and REA workflows.
* **[Testing & Upgrades](docs/testing.md)**: Cross-version acceptance pipeline, smoke criteria, and verification scripts.
* **[SDK Developer Guide](sdk/README.md)**: Guide for compiling and embedding the SDK within Chromium GN targets.
* **[Contract Harness Guide](tests/README.md)**: Running standalone contract tests and inspecting JSON event traces.
