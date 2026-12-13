---
name: engineering-workflow
description: RiArc's doc-driven human-agent engineering workflow combining `docs/`, Jujutsu (`jj`), and repository verification (`make lint`, `make test`, `make smoke`). Activate across feature development, architecture design, C ABI changes, subsystem implementation, and syncing code changes back to `docs/`.
---

# Human-Agent Engineering Workflow

Follow this seven-phase workflow so feature work stays aligned with [Product Model](../../../docs/specs/product-model.md), [SDK ABI](../../../docs/specs/sdk-abi.md), and [RiArc Roadmap](../../../docs/plans/roadmap.md).

## 1. Role Division

- `docs/` holds durable context, decisions (`decisions/`), interface proposals (`rfcs/`), roadmaps (`plans/`), external references (`research/`), and settled contracts (`architecture/`, `specs/`).
- `.agents/skills/` holds task-scoped procedures and verification checklists.
- Jujutsu (`jj`) isolates each logical change without mixing edits into unrelated working copy changes.

## 2. Standard Delivery Flow

1. **Frame requirements and references**: Check [RiArc Roadmap](../../../docs/plans/roadmap.md) alongside `docs/research/arc-analysis.md` and `docs/research/yab-analysis.md`. Record rough ideas in `docs/ideas/` (`Status: Draft`) or new external findings in `docs/research/`.
2. **Record hard-to-reverse decisions**: Evaluate trade-offs (main-thread latency, memory, process ownership, upgrade cost, SDK capability boundaries) and write settled choices into `docs/decisions/000N-...md`.
3. **Specify contracts**: Write or update an RFC in `docs/rfcs/` before changing `sdk/include/riarc.h`. Keep the C ABI free of engine C++ types and use opaque `ri_handle` identifiers and capability flags.
4. **Isolate VCS state**: Activate `jujutsu-vcs` first and inspect `jj status --no-pager`. Before editing any files, create a new empty commit with a clear description (`jj new --no-pager -m "..."`). Never leave a non-empty commit without a description. After completing work with no further pending edits, run `jj new --no-pager` to leave an empty working copy on top. When rewriting history (`rebase`, `describe` on existing commits, `squash`, `split`), preserve or restore timestamps per `.agents/skills/jujutsu-vcs/SKILL.md`.
5. **Implement across boundaries**: Keep engine adaptation inside `sdk/` and minimal reviewed patches in `patches/chromium/`. Keep AppKit window and stage ownership and SwiftUI presentation boundaries clean under `client/macos/`. Validate inputs at C ABI and external boundaries. Always choose the proper, root-cause, shipping-quality solution over shortcuts or workarounds, even when the clean fix spans storage migrations, client coordinators, and SDK layers. Keep code modular by splitting cohesive responsibilities into focused files, extensions, and types instead of growing monolithic coordinators or giant views. For any client UI, chrome, theme, or interaction work, activate `.agents/skills/arc-fidelity/SKILL.md` first.
6. **Verify**: Follow `.agents/skills/testing/SKILL.md` for new tests and `.agents/skills/code-verification/SKILL.md` to run `make format`, `make lint`, `make test`, `make smoke` (when engine artifacts exist), and live verification in the packaged `build/Riarc.app`.
7. **Sync documentation**: Update `Current State` in `docs/plans/roadmap.md` and affected contracts or RFC statuses per `.agents/skills/docs-authoring/SKILL.md`, resetting `Reviewed: true` to `false` on edited reviewed pages.

## 3. Entry Points by Task Size

- **New subsystem or C ABI feature**: Start at Phase 1 or Phase 3, moving from RFC and C ABI through SDK, client, tests, and doc sync.
- **Client-only UI or workflow work**: Check Phase 1 (`docs/specs/product-model.md` and `docs/plans/roadmap.md`), then enter at Phase 4.
- **Scoped bug fix or internal refactor**: Enter at Phase 4 and finish at Phase 6. Skip `docs/` edits when external behavior and durable constraints stay unchanged.
