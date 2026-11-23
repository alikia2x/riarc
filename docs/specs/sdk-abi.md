# SDK Interface Specification (C ABI & Arc Capabilities)

This document specifies the stable C Application Binary Interface (ABI) exported by the riarc Chromium SDK and consumed by the native AppKit client.

All C header definitions reside in `sdk/include/riarc.h`.
Indentation standard: Real tabs (`\t`), 4-column tab width.

## Architecture and Versioning Strategy

The boundary maintains a strict separation:
1. Chromium C++ types (`content::WebContents*`, `Profile*`) never cross into client code.
2. The client interacts solely with opaque 64-bit integer handles (`ri_handle`), plain structs, and versioned function tables.
3. ABI v2 (`RI_API_VERSION_2 2u`) is the single supported interface. Unsupported version requests return null.
4. Kernel upgrade acceptance freezes the v2 header, native client, and test fixture.

The current v2 implementation supports profile lifecycle, native view attachment
and detachment, visibility, focus, navigation, script evaluation, live favicon
events, profile favicon cache lookup, and application quit. Optional operations
without an implementation are null in the function table. The feature
descriptions below describe the remaining interface design.

## Types and Capabilities

### Handles and Return Codes
- `ri_handle`: Monotonically increasing 64-bit identifier. Never recycled within a process lifetime.
- `ri_status`:
  - `RI_OK (0)`: Operation accepted and succeeded.
  - `RI_INVALID_ARGUMENT (1)`: Null pointer or invalid value.
  - `RI_INVALID_HANDLE (2)`: Handle does not exist or has been closed.
  - `RI_WRONG_THREAD (3)`: Invoked outside the main UI thread.
  - `RI_NOT_READY (4)`: Subsystem or target not initialized.
  - `RI_BUSY (5)`: Profile has open tabs or operation is pending.
  - `RI_UNSUPPORTED (6)`: Feature not supported by this build.
  - `RI_CANCELLED (7)`: User or system cancelled.
  - `RI_FAILED (8)`: Underlying engine failure.

### Capability Flags (`ri_sdk_info.capabilities`)
- `RI_CAP_NATIVE_VIEW`: Can attach Cocoa NSView.
- `RI_CAP_PERSISTENT_PROFILES`: Isolated on-disk profiles.
- `RI_CAP_NAVIGATION`: Full navigation, history, and reload.
- `RI_CAP_JAVASCRIPT`: Isolated-world script execution.
- `RI_CAP_POPUP_CONTENTS`: Opener-preserving popup adoption.
- `RI_CAP_APPLICATION_EVENTS`: Dock reopen, URL launch events.
- `RI_CAP_FAVICON`: Favicon bitmap/URL extraction and profile cache lookup.
- `RI_CAP_AUDIO_MONITOR`: Tab audio playback state detection.
- `RI_CAP_MUTING`: Per-tab audio muting.
- `RI_CAP_FIND_IN_PAGE`: In-page search with match counts.
- `RI_CAP_DOWNLOADS`: Download lifecycle delegation.
- `RI_CAP_PERMISSIONS`: Native permission prompts (Camera, Mic, Location).
- `RI_CAP_CONTEXT_MENU`: Native NSMenu context menu delegation.
- `RI_CAP_DEVTOOLS`: Chrome DevTools inspection.
- `RI_CAP_ZOOM`: Page scale and zoom control.
- `RI_CAP_NAVIGATION_POLICY`: Interception of departing cross-origin links for Peek.

## Arc Workflow Feature Mapping

### 1. Visual Indicators and Loading State
- Event `RI_FAVICON_CHANGED`: Chromium's `ContentFaviconDriver` loads icons through the tab's profile and favicon cache. The event supplies the icon URL in `url` and borrowed PNG bytes in `favicon_png` / `favicon_png_size`. The PNG encodes the driver's 2x representation when available and falls back to 1x. Empty bytes clear the icon on document changes or removal. Clients copy bytes during the callback; they do not download favicon URLs themselves. Closing a tab or changing its document generation invalidates queued icon events.
- Functions `favicon_open`, `favicon_query`, `favicon_cancel`, and `favicon_close`: Read icons already associated with a page URL in the profile's Chromium favicon database. The query path performs no network request and does not require a live `WebContents`, so omnibar history rows and dormant pinned tabs can resolve icons. See the Favicon Cache Service section.
- Event `RI_LOAD_PROGRESS_CHANGED`: Delivers normalized progress from 0.0 to 1.0 via `event->progress`.
- Event `RI_NAV_STATE_CHANGED`: Supplies the bit flags `RI_NAV_CAN_GO_BACK`, `RI_NAV_CAN_GO_FORWARD`, and `RI_NAV_IS_LOADING` in `event->code`. The SDK publishes changes to history availability and loading state, including same-document navigation. Clients retain the state per tab and show the active tab's state in the sidebar controls.
- Function `tab_stop`: Halts ongoing page loading.

### 2. Audio Indicators and Tab Muting
- Event `RI_AUDIO_STATE_CHANGED`: Fired when a tab starts or stops emitting sound. Enables animated equalizer icons in the sidebar.
- Functions `tab_set_muted` and `tab_is_muted`: Allows one-click muting of noisy background tabs.

### 3. Peek and Little Arc (Navigation Policy Interception)
When clicking a link inside a Pinned Tab that leads outside the pinned anchor domain, Arc presents the destination inside a modal Peek card rather than navigating in-place.
- Event `RI_NAVIGATION_POLICY_REQUESTED`: Emitted before navigation commits.
- Function `tab_respond_navigation_policy(request_id, decision)`:
  - `RI_NAV_DECISION_ALLOW`: Proceeds with in-place navigation.
  - `RI_NAV_DECISION_CANCEL`: Aborts the navigation.
  - `RI_NAV_DECISION_OPEN_IN_NEW_TAB`: Opens destination as an unpinned Today tab.
  - `RI_NAV_DECISION_OPEN_IN_PEEK`: Client spawns an overlay Peek card to render the target.

### 4. Native Context Menus
Clients present native OS menus (AppKit `NSMenu` on macOS) rather than Chromium Views menus.
- Event `RI_CONTEXT_MENU_REQUESTED`: Delivers `request_id`, web-view-relative top-left DIP coordinates (`x`, `y`), unified capability and editing bitmask (`flags`), validated `link_url`, media `src_url`, `selection_text`, `search_provider_name`, and dynamic `ri_context_menu_item` tree (`dynamic_items`, `dynamic_item_count`).
- The client presents a native context menu (on macOS using `NSMenu.popUpContextMenu` for automatic system Services integration and native Speech controls) and completes every request once via `tab_context_menu_execute(tab, request_id, action, dynamic_command_id, &out_tab)` (handling built-in actions and `RI_CONTEXT_ACTION_DYNAMIC` items) or `tab_context_menu_dismiss(tab, request_id)`.
- Function `tab_execute_edit_command(tab, "Undo" | "Redo" | "Cut" | "Copy" | "Paste" | "PasteAndMatchStyle" | "Delete" | "SelectAll" | "Unselect")`: Dispatches standard editing actions back to the focused `WebContents`.

### 5. Find in Page
- Function `tab_find(tab, query, forward, match_case, find_next)`: Starts or advances in-page search.
- Event `RI_FIND_RESULT`: Returns `number_of_matches`, `active_match_ordinal`, and `final_update`.
- Function `tab_stop_find(tab, clear_selection)`: Dismisses search highlighting.

### 6. Native Permission Requests
- Event `RI_PERMISSION_REQUESTED`: Relays site requests for Camera, Microphone, Geolocation, or Notifications.
- Function `tab_respond_permission(request_id, decision)`: Responds with `ALLOW_ONCE`, `ALLOW_PERSISTENT`, or `DENY`.

### 7. Download Management
- Event `RI_DOWNLOAD_UPDATED`: Streams progress (`received_bytes`, `total_bytes`), target path, MIME type, and state (`IN_PROGRESS`, `COMPLETED`, `CANCELLED`, `FAILED`).
- Functions `download_pause`, `download_resume`, `download_cancel`: Controls active downloads.

### 8. DevTools and Zoom
- Functions `tab_show_devtools`, `tab_close_devtools`, `tab_inspect_element_at`: Opens detached or docked Chrome DevTools for developer inspection.
- Functions `tab_set_zoom` and `tab_get_zoom`: Controls page scale (Cmd + / Cmd -).

## Function Table Definitions

### ABI v2 Complete Arc Suite (`ri_api_v2`)
```c
typedef struct ri_api_v2 {
	uint32_t struct_size;
	uint32_t api_version;

	/* Runtime and events */
	ri_status (*get_info)(ri_sdk_info* info);
	ri_status (*set_event_callback)(ri_event_callback callback, void* context);

	/* Profile management */
	ri_status (*profile_open)(const char* profile_key, ri_handle* profile);
	ri_status (*profile_close)(ri_handle profile);

	/* Tab lifecycle and view hierarchy */
	ri_status (*tab_create)(ri_handle profile, const char* url, ri_handle* tab);
	ri_status (*tab_close)(ri_handle tab);
	ri_status (*tab_attach)(ri_handle tab, void* parent_view);
	ri_status (*tab_detach)(ri_handle tab);
	ri_status (*tab_set_visible)(ri_handle tab, int visible);
	ri_status (*tab_focus)(ri_handle tab);
	ri_status (*tab_resign_focus)(ri_handle tab);

	/* Navigation controls */
	ri_status (*tab_navigate)(ri_handle tab, const char* url);
	ri_status (*tab_stop)(ri_handle tab);
	ri_status (*tab_reload)(ri_handle tab, int ignore_cache);
	ri_status (*tab_back)(ri_handle tab);
	ri_status (*tab_forward)(ri_handle tab);

	/* Audio and muting */
	ri_status (*tab_set_muted)(ri_handle tab, int muted);
	ri_status (*tab_is_muted)(ri_handle tab, int* muted);

	/* Navigation policy (Peek link routing) */
	ri_status (*tab_respond_navigation_policy)(uint64_t request_id,
											  ri_navigation_policy_decision decision);

	/* Find in page */
	ri_status (*tab_find)(ri_handle tab,
						  const char* query,
						  int forward,
						  int match_case,
						  int find_next);
	ri_status (*tab_stop_find)(ri_handle tab, int clear_selection);

	/* Context menu commands */
	ri_status (*tab_execute_edit_command)(ri_handle tab, const char* command);

	/* Permissions */
	ri_status (*tab_respond_permission)(uint64_t request_id,
										ri_permission_decision decision);

	/* Downloads */
	ri_status (*download_cancel)(uint64_t download_id);
	ri_status (*download_pause)(uint64_t download_id);
	ri_status (*download_resume)(uint64_t download_id);

	/* Page zoom */
	ri_status (*tab_set_zoom)(ri_handle tab, double factor);
	ri_status (*tab_get_zoom)(ri_handle tab, double* factor);

	/* DevTools */
	ri_status (*tab_show_devtools)(ri_handle tab, int detached);
	ri_status (*tab_close_devtools)(ri_handle tab);
	ri_status (*tab_inspect_element_at)(ri_handle tab, int x, int y);

	/* JavaScript evaluation */
	ri_status (*tab_evaluate_javascript)(ri_handle tab,
										 uint64_t request_id,
										 const char* script);

	/* Application */
	ri_status (*request_quit)(void);

	/* Profile-scoped omnibar */
	ri_status (*omnibar_open)(ri_handle profile, ri_omnibar_callback callback, void *context,
							  ri_handle *session);
	ri_status (*omnibar_close)(ri_handle session);
	ri_status (*omnibar_query)(ri_handle session, uint64_t request_id, const char *text,
							   size_t cursor_utf8, ri_handle active_tab);
	ri_status (*omnibar_cancel)(ri_handle session);
	ri_status (*omnibar_accept)(ri_handle session, uint64_t generation, uint64_t candidate_id,
								ri_handle target_tab, ri_handle *out_tab);

	/* Profile-scoped favicon cache lookup */
	ri_status (*favicon_open)(ri_handle profile, ri_favicon_callback callback, void *context,
							  ri_handle *session);
	ri_status (*favicon_close)(ri_handle session);
	ri_status (*favicon_query)(ri_handle session, uint64_t request_id, const char *page_url);
	ri_status (*favicon_cancel)(ri_handle session);

	/* Context menu commands and request completion */
	ri_status (*tab_context_menu_execute)(ri_handle tab, uint64_t request_id,
										  ri_context_menu_action action, int32_t dynamic_command_id,
										  ri_handle *out_tab);
	ri_status (*tab_context_menu_dismiss)(ri_handle tab, uint64_t request_id);
} ri_api_v2;
```

## Engine Entry Points

```c
/* Versioned function table retrieval */
const void* ri_get_api_versioned(uint32_t requested_version);

/* Forward engine startup */
typedef struct ri_engine_config {
	uint32_t struct_size;
	int argc;
	const char* const* argv;
	void (*on_engine_ready)(void* context, const ri_api_v2* api);
	void (*on_engine_shutdown)(void* context);
	void* context;
} ri_engine_config;

ri_status ri_engine_run(const ri_engine_config* config);
```

The client executable owns `main()` and calls `ri_engine_run` once on the main thread. The call blocks for the lifetime of the browser. `on_engine_ready` fires after browser services are available and receives the versioned table; the client creates its windows from that callback. `on_engine_shutdown` fires while the engine is still alive, immediately before SDK teardown.

## Threading and Memory Guarantees

1. Main UI Thread Invariant: All functions and callbacks run on the main AppKit thread.
2. Borrowed String Lifetime: Strings in `ri_event` are borrowed and valid only during the callback.
3. Monotonic Invalidation: Closing a tab immediately invalidates its handle and drops queued tasks for that handle.

Favicon PNG bytes follow the same callback lifetime as strings. Native clients copy them before returning.

## Omnibar Service

`ri_api_v2` contains navigation and profile-scoped omnibar operations in a single table. The native browser and sample use `riarc_client_start_v2`. The function table is developed together with its clients.

`omnibar_open` binds a callback and context to a ready profile. `omnibar_query` accepts a caller request ID, UTF-8 text, a cursor byte offset at a Unicode scalar boundary, and an optional active tab from the same profile. Chromium owns URL classification, default search-engine resolution, provider ranking, and search suggestions. Queries supersede previous queries. SDK delivery captures the request ID and cancellation epoch, coalesces queued updates to the newest generation, and excludes candidates without a valid navigation destination. The native client independently rejects results for older requests and generations. Callbacks are always asynchronous on the main UI thread; payload strings and arrays are borrowed until callback return.

A snapshot identifies its session, request, and monotonically increasing generation. Candidate IDs are valid only in the latest delivered snapshot of the current query. `omnibar_accept` validates that identity and navigates an existing same-profile tab, or creates one when target is zero. It preserves Chromium transitions and POST search data. Successful committed navigation updates shortcut ranking. Cancellation, session closure, and profile closure invalidate queued results and candidate identities. Profile closure still requires all tabs to be closed.

The native command bar uses a persistent SwiftUI hosting view for its text field, candidate rows, and scrolling over an AppKit glass panel with rounded clipping and shadow. It displays up to six ranked candidates and supports arrow-key selection, Return, mouse selection, and Escape. Its top-center anchor is one third of the content viewport height from the top; result growth extends downward, with a scrolling list when vertical space is limited. Website rows distinguish titles from domains, and search rows use the search classification supplied by Chromium. Typing preserves the displayed list until a new snapshot replaces it as a batch; empty intermediate snapshots do not collapse the list. The displayed rows retain their appearance while awaiting replacement and cannot execute candidates from an older query. It waits for the first result when Return arrives before asynchronous delivery. SDK tabs attach Chromium's HistoryTabHelper; the version-pinned history eligibility patch recognizes SDK-managed contents while preserving Chromium history recording, titles, redirects, and private-profile policies.

The initial snapshot exposes destination, contents, description, edit text, default eligibility, and Chromium search-type classification. The native client resolves website-row icons through the profile favicon service using the candidate URL; icons are not embedded in snapshots. Classification spans, inline completion, candidate deletion, zero-input recommendations, native command matching, and persistent sidebar-item matching are not exposed by this version.

## Favicon Cache Service

Favicon storage is split between Chromium and the native client. Chromium owns the persistent per-profile favicon database and writes icons as page visits commit. The native client owns an in-memory cache of decoded `NSImage` objects and the page-to-icon associations used by the sidebar, address field, and command bar. The client never creates a second on-disk icon database and never fetches `/favicon.ico` or a third-party icon service itself.

- `favicon_open` binds a callback and context to a ready profile. The session reads that profile's favicon database only.
- `favicon_query` accepts a caller request ID and a valid page URL. Each request is independent; the service does not supersede earlier requests because the command bar can resolve several candidates at once.
- `ri_favicon_result` identifies the session, request, page URL, and icon URL. `found=1` accompanies borrowed PNG bytes; `found=0` reports a cache miss, not a failure.
- Callbacks are asynchronous on the main UI thread. Results posted after `favicon_cancel`, `favicon_close`, or profile closure are discarded.
- A page URL maps to an icon URL, and an icon URL maps to one decoded image. Multiple pages that reference the same icon share the image object. Queries must not be collapsed to a bare host name because paths on one site can publish different icons.
- The client validates the session-bound profile, page URL, request identity, and current row identity before applying a late result. An icon that arrives after the row or tab changed is cached but not attached to the new destination.

Live tab icons continue to arrive through `RI_FAVICON_CHANGED`. The SDK populates the event's icon URL from the committed navigation entry, including when it republishes a retained icon after same-document navigation. The client stores decoded images by icon URL and updates the page association from the tab's current URL. Empty bytes remove the page association but do not evict an image still referenced by other pages. Negative lookups are cached briefly to avoid repeated database reads while a page has no icon.

The cache is profile-scoped and bounded by decoded pixel cost, not PNG byte size. Closing a profile releases its decoded images, page associations, negative entries, and in-flight requests. Closing a live tab does not evict the page icon; dormant sidebar items can retrieve the same association without instantiating a `WebContents`.
