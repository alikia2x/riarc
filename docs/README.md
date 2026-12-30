# RiArc Documentation

- DocType: reference
- Reviewed: false
- Updated: 2026-12-31

RiArc keeps all architecture explanations, contracts, decisions, plans, guides, and external analyses as plain Markdown files under `docs/` without a separate documentation site.

Read [Documentation Standards](guides/documentation.md) before creating, editing, or moving files under `docs/`.

## Directory Structure

The table below lists each documentation folder, what it holds, and how its pages change over time.

| Directory | Contents | Lifecycle |
| :--- | :--- | :--- |
| [architecture/](architecture/overview.md) | System topology and engine host integration | Updated when settled architecture changes |
| [specs/](specs/product-model.md) | Product behavior rules and C ABI contracts | Updated when public contracts change |
| [decisions/](decisions/README.md) | Numbered architectural and product decision records | Kept unchanged once accepted, or superseded by a new entry |
| [rfcs/](rfcs/template.md) | Interface and subsystem proposals across C ABI boundaries | Draft, Accepted, Implemented, or Superseded |
| [plans/](plans/README.md) | Active roadmaps and multi-step implementation plans | Draft or Planned, with current status |
| [guides/](guides/documentation.md) | Task-oriented developer instructions and checks | Updated as repository workflows change |
| [research/](research/arc-analysis.md) | Dated analyses of Arc, Yab, and upstream browser code | Dated reference notes |
| [ideas/](ideas/README.md) | Early thoughts before formal planning or design | Draft |

## Document Index

### Architecture

- [System Architecture](architecture/overview.md) explains application ownership, AppKit integration, and RunLoop fusion.
- [Chromium Engine Hosting](architecture/engine-hosting.md) documents workspace layout, engine discovery order, and compilation steps.

### Specifications

- [Product Model Specification](specs/product-model.md) defines workspaces, pinned tabs, folders, and SQLite persistence rules.
- [SDK ABI Specification](specs/sdk-abi.md) defines the C ABI function tables, handle lifetimes, and event contracts.

### Decisions

- [Decision Records](decisions/README.md) lists all numbered architectural and product decisions.
- [0001: Unified Engine SDK Boundary](decisions/0001-engine-sdk-boundary.md) explains why RiArc packages browser engines behind a single C ABI while starting with Chromium in-process.

### Plans and Roadmap

- [Plans](plans/README.md) lists active roadmaps and subsystem plans.
- [Arc Parity and Engineering Goals](plans/arc-parity-goals.md) defines the persistent 1:1 original macOS Arc fidelity standard, zero-interference exploratory testing requirements, remaining architecture cleanup targets, and live backlog.
- [RiArc Roadmap](plans/roadmap.md) tracks the current codebase state and seven delivery milestones covering Arc's full feature set and Yab's measured refinements.

### RFCs

- [RFC Template](rfcs/template.md) defines the standard structure for subsystem design proposals.
- [RFC 0001: Omnibar Completion Service](rfcs/0001-omnibar-service.md) proposes driving the native command bar from Chromium autocomplete.
- [RFC 0002: Native Command System and Keyboard Routing](rfcs/0002-native-commands-and-context-menus.md) proposes a native command registry and menu routing across the client and engine.
- [RFC 0003: Page Context Menus and Request Lifecycle](rfcs/0003-page-context-menus.md) proposes the C ABI contract and request lifecycle for native page context menus.

### Developer Guides

- [Documentation Standards](guides/documentation.md) sets taxonomy, writing style, metadata, and review rules.
- [Testing and Upgrade Verification](guides/testing.md) documents the contract test harness and engine upgrade checks.

### Research and Ideas

- [Arc Reverse Engineering](research/arc-analysis.md) records Arc schema inspection and behavior measurement notes.
- [Yab Architecture and Feature Analysis](research/yab-analysis.md) summarizes Yab's dual-engine architecture, measured UI timings, and feature list.
- [Ideas](ideas/README.md) collects exploratory notes before they become plans or decisions.
