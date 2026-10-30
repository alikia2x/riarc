# RiArc

The web was meant to feel like magic. Arc reminded the world what a browser could be when crafted with obsession, aesthetic conviction, and deep reverence for human agency. When the original sunset, that creative conviction did not end.

RiArc stands for Revival of the Arc. It is an independent macOS browser for everyone who loved Arc's workflow — the spaces, the vertical tabs, the clean command bar — and wants it fast, native, and here to stay.

The native interface is built in Swift, AppKit, and SwiftUI, communicating with an embedded Chromium runtime through a stable C ABI. Details on the host topology and decoupled boundaries are documented in [System Architecture](docs/architecture/overview.md).

## Requirements

- macOS 14.0 or newer (Apple Silicon)
- Xcode Command Line Tools (clang++, swiftc)
- Python 3.11+
- Ninja

## Development

Build the Swift client and launch RiArc:

```bash
make run
```

If an existing engine build resides at a custom location, point to it directly:

```bash
RIARC_CHROMIUM=/path/to/Riarc.app/Contents/MacOS/Riarc make run
```

Compile the engine from source and assemble build/Riarc.app:

```bash
make sdk
```

Execute the validation suites:

```bash
make test      # Client layout and contract validator unit tests
make smoke     # End-to-end SDK contract smoke tests
make lint      # Code formatting, language compliance, and source boundaries
```

## Documentation

- [System Architecture](docs/architecture/overview.md): Host topology, AppKit integration, and RunLoop fusion.
- [C ABI Specification](docs/specs/sdk-abi.md): Function tables, event lifecycles, and handle semantics.
- [Engine Hosting](docs/architecture/engine-hosting.md): Workspace layout, discovery order, and compilation rules.
- [Product Model](docs/specs/product-model.md): Spaces, containers, folders, and SQLite state persistence.
- [Testing and Upgrades](docs/guides/testing.md): Verification pipeline, contract harness, and dual-engine acceptance.
- [Reviewed Patches](patches/chromium/README.md): Upstream Chromium patch inventory and review rules.
- [Build Scripts](scripts/README.md): Toolchain organization and execution graph.
