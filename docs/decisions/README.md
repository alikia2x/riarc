# Architectural and Product Decisions

- DocType: reference
- Reviewed: false
- Updated: 2026-11-26

Numbered decision records (`0001-...md`) capture why hard-to-reverse architectural and product choices were made in RiArc.

## Conventions

- State the choice made, the concrete constraints at the time, the alternatives ruled out, the expected consequences, and the conditions that justify revisiting the choice.
- Keep accepted records unchanged. When a later choice replaces an earlier one, add a new numbered record and mark the old record `Status: Superseded` with a link to the replacement.
- Include an explicit `YYYY-MM-DD` date on every record.

## Index

- [0001: Unified Engine SDK Boundary](0001-engine-sdk-boundary.md) (`Accepted`, `2026-11-26`) explains packaging browser engines behind a single C ABI while embedding Chromium first.
