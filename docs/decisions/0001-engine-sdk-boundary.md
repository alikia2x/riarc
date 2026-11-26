# 0001: Unified Engine SDK Boundary

- DocType: explanation
- Status: Accepted
- Reviewed: false
- Updated: 2026-11-26

*Recorded 2026-11-26.* RiArc packages its browser engine as an SDK behind one C ABI (`sdk/include/riarc.h`) so the native macOS client interacts only with opaque handles, capability flags, and plain C structs. Chromium is the initial engine hosted behind this interface, and the boundary leaves the client open to supporting additional or replacement engines later without changing client code.

## Context and Constraints

RiArc needs native macOS windowing, menus, and sidebar presentation controlled by AppKit and SwiftUI, paired with modern web rendering, Chrome extensions, and DevTools. At the same time, browser engines evolve fast and carry distinct platform strengths.

Two architectural pressures shape how the client and engine meet:

1. Directly linking Chromium C++ headers into Swift or AppKit binds every UI file to Chromium's build system and internal API churn, so a Chromium milestone upgrade would force edits across client code.
2. Comparing Yab's architecture ([Yab Architecture and Feature Analysis](../research/yab-analysis.md)) shows why engine coupling is expensive. Yab began on WebKit, added Chromium later via an out-of-process CEF helper, and had to build a separate `PageHandle` abstraction and cross-engine cookie and storage sync bridges after the fact. Defining a clean engine SDK boundary upfront lets RiArc keep all product UI, persistence, and workflow logic independent of which engine renders a tab.

## Alternatives Considered

### Direct Chromium Embedding Without a C Boundary

Hosting Chromium Views or mixing Chromium C++ headers directly into the macOS client avoids writing a C adapter layer, because client views can call `content::WebContents` and `Profile` APIs directly. We rejected this option because every Chromium upgrade would break client compilation and make adding or testing another engine impossible without rewriting the application shell.

### Unified Engine SDK Behind a C ABI (Selected)

The Swift and AppKit client owns `main()`, `NSApplication`, `NSWindow`, menus, and workspace persistence. It starts and drives the engine exclusively through `sdk/include/riarc.h` using opaque `ri_handle` identifiers, versioned function tables (`ri_api_v2`), capability bitmasks (`RI_CAP_*`), and main-thread event callbacks.

In the current implementation, the SDK hosts Chromium in-process by fusing `base::MessagePumpApple` with AppKit's `CFRunLoop` and returning `WebContentsViewCocoa` views to `ContentStageView`. All Chromium-specific adaptation sits behind the SDK boundary in `sdk/chromium/` and a minimal patch set in `patches/chromium/`.

## Decision

1. Keep the C ABI in `sdk/include/riarc.h` as the sole contract between the native client and any browser engine SDK.
2. Package Chromium as the initial engine SDK implementation behind `ri_api_v2`, keeping client code free of Chromium headers and C++ symbols.
3. Expose optional or engine-specific capabilities through `ri_sdk_info.capabilities` (`RI_CAP_*`) and null-checkable function pointers so future engines (such as WebKit or an out-of-process host) can implement the same contract cleanly.

## Consequences and Revisit Conditions

- Adding a new browser capability requires extending `sdk/include/riarc.h` via an RFC before writing engine or client code, which keeps the interface disciplined across engine upgrades.
- While Chromium runs in-process, browser-process assertions or main-thread I/O affect the host application directly. Both client and SDK code must keep disk and network I/O off the main thread.
- When RiArc later evaluates adding a second engine (for example WebKit for system features like Apple Pay or lower-memory background tabs, or moving an engine out of process), the new adapter only needs to implement the existing C ABI contract and advertise its supported `RI_CAP_*` flags. Any cross-engine cookie or profile sharing policy would be designed as a separate decision at that time.

## Related Resources

- [System Architecture](../architecture/overview.md)
- [SDK ABI Specification](../specs/sdk-abi.md)
- [Testing and Upgrade Verification](../guides/testing.md)
- [Yab Architecture and Feature Analysis](../research/yab-analysis.md)
