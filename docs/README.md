# RiArc Documentation

This directory contains the technical documentation, specifications, architecture, and developer guides for RiArc.

Documentation is organized by operational purpose and audience into dedicated subdirectories. Refer to [Documentation Standards](guides/documentation.md) for categorization rules and writing standards.

## Index

### Architecture (Current State)
- [System Architecture](architecture/overview.md): System topology, native AppKit application ownership, embedded Chromium runtime, and C ABI isolation.
- [Chromium Engine Hosting](architecture/engine-hosting.md): Directory conventions, engine discovery order, configuration, and compilation pipeline.

### Specifications (Current State)
- [Product Model Specification](specs/product-model.md): Arc workflow entities, SQLite persistence state machine, and interaction invariants.
- [SDK ABI Specification](specs/sdk-abi.md): Stable C ABI definition, handle lifecycles, versioned function tables, and event contracts.

### RFCs (Future Plans)
- [RFC Index and Template](rfcs/template.md): Template and lifecycle process for architectural proposals and subsystem designs.
- [RFC 0001: Omnibar Completion Service](rfcs/0001-omnibar-service.md): Architecture proposal for driving the native command bar from Chromium's autocomplete engine.
- [RFC 0002: Native Command System and Keyboard Routing](rfcs/0002-native-commands-and-context-menus.md): Unified native command registry, AppKit menu bar, keyboard routing pipeline, and tab editing delegation.
- [RFC 0003: Page Context Menus and Request Lifecycle](rfcs/0003-page-context-menus.md): Request-scoped C ABI contract, coordinate transformation, and renderer lifecycle for native page context menus.

### Developer Guides (How-To & Manuals)
- [Documentation Standards](guides/documentation.md): Purpose-driven taxonomy, evergreen rules, and language compliance.
- [Testing and Upgrade Verification](guides/testing.md): Automated verification pipeline, contract test harness, and immutability validation.

### Research & Analysis (Auxiliary)
- [Arc Reverse Engineering](research/arc-analysis.md): Arc behavior extraction, schema analysis (`StorableSidebar.json`), and offline bypass procedures.
