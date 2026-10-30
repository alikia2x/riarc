# Contributor and Agent Guide

This document defines repository standards, architecture boundaries, and workflow conventions for contributors and automated agents.

## Project Overview

riarc is a native macOS browser implementing the Arc workflow on top of a custom Chromium SDK.

The core principles:
1. Native macOS client: AppKit owns windows, Chromium content hosting, and sidebar presentation. SwiftUI renders sidebar content and its state-driven interactions.
2. Decoupled data model: Spaces, profiles, pinned tabs, and folders persist in SQLite. Chromium web contents are runtime attachments.
3. Inversion of control: Chromium runs as a headless rendering host. The AppKit client owns top-level windows and user commands.
4. Kernel upgrade resilience: Chromium version upgrades must only touch the SDK adapter; client code and test fixtures remain unchanged.

## Architecture Boundaries

The architecture maintains four key boundaries:

Window management
Chromium runs with --no-startup-window and never creates top-level NSWindow instances. It yields content views (WebContentsViewCocoa) to the client.

C ABI boundary
The boundary in sdk/include/riarc.h uses C ABI conventions: opaque 64-bit integer handles (ri_handle), versioned function tables, and plain structs. Client code does not include Chromium C++ headers or link Chromium symbols.

State and runtime decoupling
Sidebar items (pinned tabs, folders, favorites) exist independently of whether their backing web page is instantiated. Closing a pinned tab destroys its WebContents to free resources while retaining the sidebar entry. Navigating a pinned tab updates currentURL while preserving anchorURL.

Profile isolation
Profiles define the physical storage and security boundary for cookies, storage, and history. Spaces belong to a profile; spaces sharing a profile share authentication context, while switching profiles switches storage partitions.

## Version Control

This repository uses Jujutsu (jj) instead of Git.

Agents and contributors must follow these VCS rules:
1. Use jj commands (e.g. `jj status`, `jj diff`, `jj describe`, `jj log`) for inspecting and recording changes.
2. When running jj in scripts or non-interactive shells, pass `--no-pager` or set `TERM=dumb` to prevent interactive pagers from hanging.
3. Keep the working copy clean. Use `jj describe -m "..."` to give every logical change a clear, concise description.
4. Review changes with `jj diff` before completing tasks.

## Code Standards

Implementation split:
- Chromium SDK and bridge: Objective-C++ (.mm) and C++20.
- Native client: Swift, AppKit, and SwiftUI. Window and content stage hierarchies remain AppKit. Sidebar content uses SwiftUI through a persistent AppKit hosting view; sidebar presentation and resize handling remain AppKit.
- Automation and harness: Python 3.11+ and zsh/bash.

Safety and lifetimes:
- Never expose content::WebContents or internal Chromium pointers across the SDK boundary.
- Validate handles and monotonic generation tokens in callbacks to prevent delivery to closed tabs or profiles.
- SDK calls and client callbacks execute on the main UI thread. Disk and network I/O must not block the main thread.

Language requirement:
- All code, comments, docstrings, commit messages, and documentation must be in English.

Formatting and indentation standards:
- C, C++, Objective-C, and Shell files MUST use real tabs (`\t`) with 4-column tab width. Soft tabs or 2-space indentation in C code are strictly forbidden.
- Python files use 4 spaces.
- JSON, YAML, and GN files use 2 spaces.
- Run `make format` to format C/C++/ObjC code using the repository `.clang-format`.
- Run `make lint` to verify formatting, language compliance, boundary rules, and unit tests before committing.
- Run `make help` to inspect all available engineering and verification targets.

## Documentation Standards

Documentation must remain factual, dense, and evergreen:
- State concrete capabilities, invariants, and limitations directly without defensive disclaimers.
- Do not write bug-hunting narratives, personal diaries, or ephemeral status logs into specification or architecture documents.
- Only link to files and symbols that exist in the repository.
- Avoid decorative formatting such as ASCII art boxes, repetitive horizontal rules, and excessive bolding.
- Always reference existing documentations to keep style consistent.
- Never use split lines, use bold syntax on every list item, or use ASCII graph.
