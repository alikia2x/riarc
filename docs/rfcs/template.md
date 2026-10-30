# RFC XXXX: [Title]

- Status: Draft | Accepted | Implemented | Superseded
- Date: YYYY-MM-DD

## Summary

A concise summary of the proposed subsystem, architectural change, or capability.

## Context and Motivation

The problem being addressed, technical drivers, and requirements. Explain why existing architecture or interfaces are insufficient.

## Detailed Design

Technical specification of the design across architectural boundaries:

### Chromium Adapter Integration
Upstream services, configuration flags, and host lifecycle management.

### C ABI Boundary
Exported functions, `ri_handle` semantics, struct layouts, capability flags, and event structures. Adhere strictly to the C ABI conventions in `docs/specs/sdk-abi.md`.

### Native Client Integration
AppKit/SwiftUI presentation, coordinator event dispatching, and state management.

## Drawbacks and Invariants

Architectural trade-offs, performance implications, memory ownership rules, and failure handling.

## Alternatives Considered

Other approaches evaluated and reasons for rejection.

## Upstream References

Verbatim external Chromium or platform references (e.g. `components/subsystem/header.h`).
