# RFC 0001: Omnibar Completion Service

- Status: Accepted
- Date: 2026-10-30

## Summary

This RFC specifies the integration design for driving the native command bar from Chromium's autocomplete engine without embedding Chrome's omnibox UI or Views hierarchies. The boundary adheres to the C ABI specifications in docs/specs/sdk-abi.md and the window ownership model in docs/architecture/overview.md.

## Context and Motivation

The native command bar requires candidate suggestions, search queries, browsing history, and bookmark matches while preserving the native AppKit window presentation.

Standard Chromium couples autocomplete candidates with Views location-bar components (`OmniboxViewViews`, `OmniboxPopupViewViews`). To preserve inversion of control, riarc extracts completion candidates via Chromium's background autocomplete subsystems and transmits snapshots across the C ABI to AppKit.

## Detailed Design

### Chromium Host Services

The autocomplete engine operates through two core components:

`AutocompleteController`:
- Accepts `AutocompleteInput` instances and dispatches ranked `AutocompleteResult` updates through `Observer::OnResultChanged`.
- Invoking `Start` notifies synchronously with initial cached matches and emits asynchronous updates as background providers complete.
- Issuing a new query supersedes in-flight queries; calling `Stop` cancels subsequent provider notifications.
- Neither operation requires Views hierarchies or top-level browser windows.

`ChromeAutocompleteProviderClient`:
- Bound to an active `Profile` and an optional `WebContents` accessor.
- Manages history databases, in-memory URL indexes, bookmarks, search engine templates, network suggestion requests, shortcuts, and profile preferences.
- `AutocompleteControllerConfig::provider_types` defaults to zero; the adapter explicitly configures history URL, history quick, search, keyword, and shortcuts providers.
- Remote suggestions respect profile search preferences, network connectivity, and provider policies. Empty-input suggestions consume current page context and focus state.

Text classification and match payload:
- `AutocompleteMatch` provides destination URLs, primary/secondary text, classification spans, `fill_into_edit`, `inline_autocompletion`, default match eligibility, relevance scores, and match type.
- Character offset mapping: Autocomplete text offsets in Chromium originate in UTF-16 code units. The C ABI defines explicit UTF-8 character boundaries to avoid offset mismatches in native Swift strings.
- Autofill, credentials, and payment data belong to distinct subsystems and remain outside this completion boundary.

### History Recording Integration

SDK tabs manage WebContents directly and intentionally do not belong to Chromium's native desktop browser window collections. Consequently, `HistoryTabHelper::IsEligibleTab` rejects SDK tabs by default.

To record browsing history without violating window inversion, the adapter attaches Chromium's HistoryTabHelper to SDK contents. A version-pinned eligibility patch recognizes SDK-managed WebContents through `riarc::IsSDKWebContents`. Chromium retains responsibility for visit transitions, redirect chains, titles, and private-profile restrictions. Successful candidate navigation updates ShortcutsBackend learning.

### C ABI and Session Contract

The autocomplete service boundary operates as a stateful session:

1. Session lifecycle:
   - Dedicated open and close calls bind an autocomplete session to an active profile handle (`ri_handle`).
   - Closing a session or closing the backing profile immediately cancels active requests and invalidates pending generation tokens.

2. Query dispatch and snapshot synchronization:
   - Queries pass caller-assigned request tokens, UTF-8 text buffers, cursor/selection bounds, active URL, and focus context.
   - Synchronous matches from Chromium are staged and dispatched via the standard event loop to guarantee asynchronous caller delivery.
   - Result snapshots supply request and snapshot generation counters, stable candidate identifiers, completion strings, classification spans, icon categories, and default match flags.

3. Candidate acceptance and action execution:
   - Accepting or deleting candidates takes session handle, snapshot generation, and candidate identifier.
   - Match execution (resolving search templates, POST parameters, transitions, and shortcut statistics) occurs within the SDK adapter.
   - Target navigations route into SDK-owned tab handles rather than triggering Chrome's default window-opening routines.

### Native Client Integration

- The command bar in the native client requests candidate snapshots from the autocomplete session while typing.
- Switch-to-tab candidates remain a native client responsibility: Chromium's `TabMatcherDesktop` enumerates desktop `Browser` instances and cannot inspect dormant or active items in riarc's persistent sidebar model. The client merges its own tab matches with SDK candidate snapshots.
- Suggestion favicons reuse the profile-scoped favicon cache lookup for candidate page URLs. The native client requests icons only for visible website rows; search rows keep their search icon. Live tab favicons remain scoped to live `ri_handle` tabs and share decoded images with command-bar rows that reference the same icon URL.

## Drawbacks and Invariants

- HistoryTabHelper eligibility requires a small version-pinned Chromium patch.
- Text classification spans must be converted from UTF-16 to UTF-8 byte offsets on the adapter side before crossing the C ABI boundary.
- Memory lifetimes for candidate snapshots follow standard SDK borrowed-payload semantics: strings and arrays are borrowed for the duration of the event callback.

## Upstream References

The following upstream Chromium components provide the completion infrastructure:
- `components/omnibox/browser/autocomplete_controller.h`: Controller lifecycle and observer dispatch.
- `components/omnibox/browser/autocomplete_controller_config.h`: Provider bitmask configuration.
- `components/omnibox/browser/autocomplete_input.h`: Input parameters, cursor state, focus state.
- `components/omnibox/browser/autocomplete_match.h`: Candidate payload and classification structures.
- `chrome/browser/autocomplete/chrome_autocomplete_provider_client.h`: Profile-backed completion dependencies.
- `chrome/browser/history/history_tab_helper.cc`: Navigation visit recording logic.
- `chrome/browser/ui/omnibox/chrome_omnibox_client.cc`: Candidate acceptance and shortcut updates.

## Implementation Scope

The initial implementation provides profile-scoped sessions, asynchronous ranked snapshots, stale-result invalidation, candidate acceptance with POST and transition semantics, native candidate selection, and Chromium history recording. Website-row icons are resolved separately through the profile favicon cache service rather than embedded in each snapshot. See `docs/specs/sdk-abi.md` for the shipped contract and remaining payload features. Classification spans, inline completion, candidate deletion, and zero-input contracts remain design targets.
