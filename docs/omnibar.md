# Omnibar Service Boundary

The Chromium completion engine can supply candidates to the native command bar
without embedding Chrome's omnibox UI. This is a source-level integration design;
no completion controller, history recorder, or omnibar SDK entry point is implemented.
The SDK boundary follows [spec-sdk.md](spec-sdk.md) and the window ownership rules in
[architecture.md](architecture.md).

## Chromium services

`AutocompleteController` accepts `AutocompleteInput` and publishes ranked
`AutocompleteResult` snapshots through `Observer::OnResultChanged`. `Start` can
notify synchronously and then publish asynchronous updates. A new query can
replace the current query; `Stop` cancels most subsequent provider notifications.
Neither operation requires a Views popup or a top-level Chromium window.

`ChromeAutocompleteProviderClient` accepts a `Profile` and an optional WebContents
getter. It supplies history, in-memory URL indexes, bookmarks, search engine
templates, suggestions networking, shortcuts, and preference checks.
`AutocompleteControllerConfig::provider_types` defaults to zero, so an adapter
must explicitly select providers. A first integration can enable history URL,
history quick, search, keyword, and shortcuts providers. Remote suggestions depend
on the profile's search engine, preferences, connectivity, and provider policies.
Empty-input suggestions need appropriate focus and current-page context.

`AutocompleteMatch` supplies destination URL, primary and secondary text,
classification spans, `fill_into_edit`, `inline_autocompletion`, default-match
eligibility, relevance, match type, and deletion eligibility. These fields cover
the candidate list, highlighted matching text, and selected completion suffix
shown in the reference UI. Text positions originate in UTF-16; the C interface
must specify its offset encoding rather than applying UTF-16 offsets to UTF-8 bytes.
Form Autofill, passwords, and payment details are separate browser subsystems.

## History prerequisites

The SDK currently creates bare WebContents. Its back/forward navigation list is
not a profile-wide, persistent omnibar history database. Adding a completion
controller alone will not record visits made in SDK tabs.

Attaching `HistoryTabHelper` alone is also insufficient on desktop:
`HistoryTabHelper::IsEligibleTab` requires membership in Chromium's browser tab
collection, which SDK-owned tabs intentionally do not have. A production adapter
needs an explicit history recording integration with the profile's HistoryService,
including committed main-frame visits, redirects, titles, transitions, deletion,
and private-profile rules. It must not use the helper's testing eligibility override
or create a Chrome browser window to satisfy that check.

Successful suggestion acceptance also updates the shortcuts backend in Chrome.
An SDK acceptance operation must preserve that bookkeeping if learned completion
ranking is expected; directly navigating to a copied candidate URL does not provide it.

## Proposed C interface responsibilities

- Open and close a completion session bound to an existing profile handle.
- Query text with a caller request ID, cursor/selection positions, current URL,
  and focus context. Queue SDK delivery even when Chromium returns initial matches
  synchronously. Snapshot the results before returning to Chromium.
- Publish ordered candidate snapshots with request and snapshot generations,
  stable candidate tokens, completion text, text classifications, icon descriptors,
  default-match eligibility, and completion status. Borrowed arrays and strings
  follow the existing event lifetime rules.
- Cancel a request and invalidate earlier snapshots on a replacement query,
  session close, or profile close. Chromium cancellation alone is insufficient
  to reject every late result; validate SDK generation tokens too.
- Accept or delete a candidate by session, snapshot generation, and candidate token.
  Keep the underlying match in the adapter. Search template resolution, POST data,
  navigation transitions, and successful-navigation shortcut updates belong there.
  Route accepted navigation into SDK-owned contents, avoiding Chrome's
  `ChromeOmniboxClient::OnAutocompleteAccept` window-opening path.

Suggestion icons can reuse the profile favicon service for historical URLs.
The current tab favicon event is scoped to a live tab and does not provide
arbitrary history-candidate icons by itself.

## Native tab results

Switch-to-tab results remain a separate client feature. Chromium's desktop
`TabMatcherDesktop` enumerates browser windows and their tab strips; it does not
discover the client's sidebar model or its inactive persistent items. The proposed
service excludes open-tab providers and browser tab IDs. The client can later
merge its own handle-based tab results with service candidates.

## Source references

The reviewed sources are under the canonical `engine/current/src` checkout:

- `components/omnibox/browser/autocomplete_controller.h`: lifecycle and result observer.
- `components/omnibox/browser/autocomplete_controller_config.h`: provider configuration.
- `components/omnibox/browser/autocomplete_input.h`: text, cursor, focus, inline completion.
- `components/omnibox/browser/autocomplete_match.h`: match payload and acceptance metadata.
- `chrome/browser/autocomplete/chrome_autocomplete_provider_client.h`: profile services.
- `chrome/browser/ui/webui/omnibox/omnibox_page_handler.cc`: controller construction outside the location bar.
- `chrome/browser/history/history_tab_helper.cc`: recording and desktop tab eligibility.
- `chrome/browser/ui/omnibox/chrome_omnibox_client.cc`: acceptance and successful-navigation shortcuts.
- `chrome/browser/autocomplete/tab_matcher_desktop.cc`: Chromium tab discovery.
