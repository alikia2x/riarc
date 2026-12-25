# SDK Interface Specification (C ABI)

- DocType: reference
- Reviewed: false
- Updated: 2026-12-25

The RiArc browser engine exports a versioned C Application Binary Interface (ABI) defined in `sdk/include/riarc.h` and consumed by the native macOS client.

Indentation standard in `sdk/include/riarc.h`: real tabs (`\t`) with 4-column tab width.

## Architecture and Versioning Strategy

The C ABI boundary enforces four invariants:

1. Engine C++ types never cross into client code.
2. Clients interact exclusively through opaque 64-bit integer handles (`ri_handle`), plain C structs, and versioned function tables.
3. ABI v2 (`RI_API_VERSION_2`, value `2u`) is the single supported interface. Requests for unsupported versions return `NULL`.
4. Structs that grow across ABI v2 revisions carry a `struct_size` field and append new fields at the end. Callers zero-initialize caller-supplied structs, set `struct_size = sizeof(...)`, and check capability bits in `ri_sdk_info.capabilities` before calling optional features.

### Engine Entry Points

```c
const void *ri_get_api_versioned(uint32_t requested_version);

typedef struct ri_engine_config {
	uint32_t struct_size;
	int argc;
	const char *const *argv;
	void (*on_engine_ready)(void *context, const ri_api_v2 *api);
	void (*on_engine_shutdown)(void *context);
	void *context;
} ri_engine_config;

ri_status ri_engine_run(const ri_engine_config *config);

typedef int (*ri_client_start_v2_fn)(const ri_api_v2 *api);
typedef void (*ri_client_stop_fn)(void);
```

The client executable owns `main()` and calls `ri_engine_run` once on the main thread. The call blocks for the lifetime of the browser. `on_engine_ready` fires once browser services are ready and delivers the `ri_api_v2` function table. `on_engine_shutdown` fires while the engine is still alive, immediately before SDK teardown. The host-started callbacks (`ri_client_start_v2_fn`, `ri_client_stop_fn`) support contract-test dylib injection in non-release builds.

## Handles, Status Codes, and Capabilities

### Handles and Return Codes

- `ri_handle`: Monotonically increasing 64-bit identifier (`uint64_t`), never recycled within a process lifetime. Zero indicates an absent handle.
- `ri_status`:
  - `RI_OK` (`0`): Operation accepted and succeeded.
  - `RI_INVALID_ARGUMENT` (`1`): Null pointer, invalid `struct_size`, or out-of-range value.
  - `RI_INVALID_HANDLE` (`2`): Handle or request ID does not exist or has been closed.
  - `RI_WRONG_THREAD` (`3`): Invoked outside the main UI thread.
  - `RI_NOT_READY` (`4`): Subsystem or target profile is not initialized.
  - `RI_BUSY` (`5`): Profile has open tabs or windows, or a conflicting lifecycle operation is pending.
  - `RI_UNSUPPORTED` (`6`): Feature is not supported on this platform or build.
  - `RI_CANCELLED` (`7`): Operation cancelled by user or host.
  - `RI_FAILED` (`8`): Underlying engine failure.
- `ri_renderer_exit_reason`: Delivered in `ri_event.code` for `RI_RENDERER_TERMINATED` (`RI_RENDERER_EXIT_UNKNOWN`, `RI_RENDERER_EXIT_NORMAL`, `RI_RENDERER_EXIT_ABNORMAL`, `RI_RENDERER_EXIT_CRASHED`, `RI_RENDERER_EXIT_KILLED`, `RI_RENDERER_EXIT_OUT_OF_MEMORY`, `RI_RENDERER_EXIT_LAUNCH_FAILED`).

### SDK Info and Capability Flags (`ri_sdk_info.capabilities`)

`get_info` populates `ri_sdk_info` with `api_version`, the 64-bit `capabilities` bitmask, and engine identification strings (`engine`, `engine_version`, `engine_revision`). The table below lists every capability bit defined in `sdk/include/riarc.h`.

| Bit Range | Capability Flags | Feature Area |
| :--- | :--- | :--- |
| 0 to 6 | `RI_CAP_NATIVE_VIEW`, `RI_CAP_PERSISTENT_PROFILES`, `RI_CAP_NAVIGATION`, `RI_CAP_JAVASCRIPT`, `RI_CAP_POPUP_CONTENTS`, `RI_CAP_APPLICATION_EVENTS`, `RI_CAP_FAVICON` | Core hosting, profiles, navigation, isolated JS, popups, app events, favicons |
| 7 to 15 | `RI_CAP_AUDIO_MONITOR`, `RI_CAP_MUTING`, `RI_CAP_FIND_IN_PAGE`, `RI_CAP_DOWNLOADS`, `RI_CAP_PERMISSIONS`, `RI_CAP_CONTEXT_MENU`, `RI_CAP_DEVTOOLS`, `RI_CAP_ZOOM`, `RI_CAP_NAVIGATION_POLICY` | Audio state, muting, find, downloads, permissions, context menus, DevTools, zoom, Peek policy |
| 16 to 24 | `RI_CAP_SITE_DATA`, `RI_CAP_HISTORY`, `RI_CAP_HANG_MONITOR`, `RI_CAP_PUBLIC_SUFFIX`, `RI_CAP_DEVTOOLS_PANELS`, `RI_CAP_PAGE_CAPTURE`, `RI_CAP_SECURITY_INFO`, `RI_CAP_NAVIGATION_STACK`, `RI_CAP_DEVTOOLS_HOSTING` | Site data, paginated history, hang monitor, PSL domain match, targeted DevTools panels, capture, TLS security, nav stack, native DevTools hosting |
| 25 to 32 | `RI_CAP_PERMISSION_DISMISS`, `RI_CAP_THEME_COLOR`, `RI_CAP_OMNIBAR_METADATA`, `RI_CAP_CAPTURE_RESIZE`, `RI_CAP_DOCK_MENU`, `RI_CAP_WINDOW_HOST`, `RI_CAP_NAVIGATION_LIFECYCLE`, `RI_CAP_EDITABLE_STATE` | Permission dismiss, theme colors, omnibar categories/inline completion, GPU capture resize, Dock menu, headless window host, nav commit/abort events, focused editable query |
| 33 to 37 | `RI_CAP_EXTENSIONS`, `RI_CAP_EXTENSION_COMMANDS`, `RI_CAP_EXTENSION_OMNIBOX`, `RI_CAP_UNLIMITED_HISTORY`, `RI_CAP_BROWSER_IMPORT` | MV3 extensions, `chrome.commands`, extension omnibox, unlimited history retention, async batch browser import |
| 38 to 45 | `RI_CAP_HTTP_AUTH`, `RI_CAP_JS_DIALOGS`, `RI_CAP_COLOR_CHOOSER`, `RI_CAP_PICTURE_IN_PICTURE`, `RI_CAP_SAVE_PAGE`, `RI_CAP_DOWNLOAD_PREFS`, `RI_CAP_PASSWORD_PROMPTS`, `RI_CAP_AUTOFILL_PROMPTS` | HTTP auth, JS dialogs and `beforeunload`, color chooser, Picture-in-Picture, Save Web Page, download prefs, password and autofill prompts |

On macOS, the engine uses its built-in in-page color picker, omits `RI_CAP_COLOR_CHOOSER` from `ri_sdk_info.capabilities`, and returns `RI_UNSUPPORTED` from `tab_respond_color_chooser`. All other 45 capability flags are advertised.

## Event Catalog (`ri_event` and `ri_event_type`)

Events are delivered asynchronously on the main UI thread via `ri_event_callback(void *context, const ri_event *event)`. Common fields on `ri_event` include `struct_size`, `type`, `profile`, `tab`, `related_tab`, `request_id`, `code`, `text`, `url`, `progress`, `boolean_flag`, `page_url`, and typed payload pointers.

The table below groups all `ri_event_type` values and their payload structs.

| Category | Event Types | Payload Fields |
| :--- | :--- | :--- |
| Core lifecycle | `RI_PROFILE_READY`, `RI_TITLE_CHANGED`, `RI_SCRIPT_RESULT`, `RI_POPUP_CREATED`, `RI_RENDERER_TERMINATED`, `RI_CLOSE_REQUESTED` | `profile`, `tab`, `related_tab`, `request_id`, `code`, `text`, `url` |
| Application events | `RI_APP_REOPEN_REQUESTED`, `RI_OPEN_URL_REQUESTED`, `RI_NEW_TAB_REQUESTED`, `RI_NEW_WINDOW_REQUESTED` | `url` (for `RI_OPEN_URL_REQUESTED`) |
| Navigation and loading | `RI_NAVIGATION_STARTED`, `RI_NAVIGATION_FINISHED`, `RI_NAVIGATION_COMMITTED`, `RI_NAVIGATION_ABORTED`, `RI_LOAD_PROGRESS_CHANGED`, `RI_NAV_STATE_CHANGED` | `progress` (0.0 to 1.0), `code` (`RI_NAV_CAN_GO_BACK`, `RI_NAV_CAN_GO_FORWARD`, `RI_NAV_IS_LOADING`), `navigation` (`ri_navigation_data`) |
| Visual and media | `RI_FAVICON_CHANGED`, `RI_THEME_COLOR_CHANGED`, `RI_AUDIO_STATE_CHANGED`, `RI_FULLSCREEN_CHANGED`, `RI_PIP_STATE_CHANGED` | `favicon_png` and `favicon_png_size`, `page_url`, `theme_color` (`ri_theme_color`), `boolean_flag` |
| Interactive routing | `RI_NAVIGATION_POLICY_REQUESTED`, `RI_CONTEXT_MENU_REQUESTED`, `RI_FIND_RESULT`, `RI_ZOOM_CHANGED`, `RI_RENDERER_UNRESPONSIVE`, `RI_RENDERER_RESPONSIVE` | `request_id`, `context_menu` (`ri_context_menu_data`), `find_result` (`ri_find_data`), `progress` (zoom factor) |
| Permissions and downloads | `RI_PERMISSION_REQUESTED`, `RI_PERMISSION_CANCELLED`, `RI_DOWNLOAD_UPDATED`, `RI_SITE_DATA_CLEARED`, `RI_HISTORY_CLEARED` | `code` (`ri_permission_type`), `download` (`ri_download_data`), `boolean_flag` (`ri_site_data_scope`) |
| DevTools | `RI_DEVTOOLS_STATE_CHANGED`, `RI_DEVTOOLS_ACTIVATE_REQUESTED` | `devtools` (`ri_devtools_state`) |
| MV3 extensions | `RI_EXTENSIONS_CHANGED`, `RI_EXTENSION_POPUP_OPENED`, `RI_EXTENSION_POPUP_RESIZED`, `RI_EXTENSION_POPUP_CLOSED`, `RI_EXTENSION_PROMPT_REQUESTED`, `RI_EXTENSION_PROMPT_CANCELLED`, `RI_EXTENSION_INSTALL_COMPLETED`, `RI_EXTENSION_INSTALL_FAILED` | `extension_popup` (`ri_extension_popup_data`), `extension_prompt` (`ri_extension_prompt_data`), `text` |
| Web platform prompts | `RI_AUTH_REQUESTED`, `RI_AUTH_CANCELLED`, `RI_JS_DIALOG_REQUESTED`, `RI_JS_DIALOG_CANCELLED`, `RI_BEFOREUNLOAD_COMPLETED`, `RI_COLOR_CHOOSER_REQUESTED`, `RI_COLOR_CHOOSER_CANCELLED`, `RI_PASSWORD_PROMPT_REQUESTED`, `RI_PASSWORD_PROMPT_CANCELLED`, `RI_AUTOFILL_PROMPT_REQUESTED`, `RI_AUTOFILL_PROMPT_CANCELLED` | `auth_challenge` (`ri_auth_challenge_data`), `js_dialog` (`ri_js_dialog_data`), `color_chooser` (`ri_color_chooser_data`), `password_prompt` (`ri_password_prompt_data`), `autofill_prompt` (`ri_autofill_prompt_data`), `boolean_flag` |

## Feature Contracts

### Navigation, Security, Theme Color, and Page Capture

- Navigation controls (`tab_navigate`, `tab_stop`, `tab_reload`, `tab_back`, `tab_forward`) report progress via `RI_LOAD_PROGRESS_CHANGED`, history and loading flags via `RI_NAV_STATE_CHANGED`, and commit/abort details (document epoch, same-document flag, error page flag, network error code) via `RI_NAVIGATION_COMMITTED` and `RI_NAVIGATION_ABORTED`.
- `tab_get_navigation_stack` invokes `ri_navigation_stack_callback` synchronously with the tab's authoritative back/forward entries (`ri_navigation_entry`), and `tab_go_to_navigation_index` jumps directly to a stack index.
- `tab_get_security_info` invokes `ri_security_info_callback` synchronously with `ri_security_info` (`ri_security_state`, certificate status flags, subject/issuer names, validity timestamps, and DER-encoded `ri_der_certificate` chain).
- `tab_get_theme_color` and `RI_THEME_COLOR_CHANGED` deliver `ri_theme_color` containing the effective resolved sRGB color along with separate page meta theme-color and main-frame background channels.
- `tab_capture_page` captures viewports (`RI_CAPTURE_VIEWPORT`, with optional DIP clip rectangle and GPU-side `target_pixel_width` / `target_pixel_height` downscaling), full pages (`RI_CAPTURE_FULL_PAGE`), or mobile portrait frames (`RI_CAPTURE_PORTRAIT`), delivering borrowed PNG bytes in `ri_capture_result`. `tab_cancel_capture` cancels an in-flight capture (`request_id=0` cancels any active capture on the tab).

### Headless Window Host Registration

- `window_register`, `window_unregister`, `window_set_active`, and `window_sync_tabs` mirror native client windows and ordered tab lists into the engine without creating engine-owned OS windows.
- `set_dock_menu_callback` registers a `ri_dock_menu_callback` returning a `+1` retained platform menu object cast to `void *`, or `NULL` to restore the standard Dock menu.

### Navigation Policy (Peek) and Context Menus

- `RI_NAVIGATION_POLICY_REQUESTED` fires before cross-origin navigations commit. Clients complete each request with `tab_respond_navigation_policy(request_id, decision)` using `RI_NAV_DECISION_ALLOW`, `RI_NAV_DECISION_CANCEL`, `RI_NAV_DECISION_OPEN_IN_NEW_TAB`, or `RI_NAV_DECISION_OPEN_IN_PEEK`.
- `RI_CONTEXT_MENU_REQUESTED` supplies top-left DIP coordinates (`x`, `y`), the 64-bit capability/media/spellcheck flag mask (`RI_CONTEXT_FLAG_*`), link/media/page/frame URLs, selection text, search provider name, misspelled word and dictionary suggestions, and a recursive `ri_context_menu_item` tree for dynamic extension items.
- Clients complete every context menu request once via `tab_context_menu_execute(tab, request_id, action, dynamic_command_id, &out_tab)` (covering built-in `ri_context_menu_action` values and `RI_CONTEXT_ACTION_DYNAMIC`) or `tab_context_menu_dismiss(tab, request_id)`.
- `tab_execute_edit_command` dispatches standard edit and print commands (`"Undo"`, `"Redo"`, `"Cut"`, `"Copy"`, `"Paste"`, `"PasteAndMatchStyle"`, `"Delete"`, `"SelectAll"`, `"Unselect"`, `"Print"`). `tab_is_focused_element_editable` queries whether the tab's active DOM element accepts text input.

### Permissions, Site Data, Downloads, and Save Page

- `RI_PERMISSION_REQUESTED` relays requests across 17 `ri_permission_type` values (geolocation, notifications, audio/video/display capture, clipboard, automatic downloads, MIDI sysex, window management, idle detection, local fonts, keyboard/pointer lock, local/loopback network, sensors, storage access). Clients respond with `tab_respond_permission` (`RI_PERMISSION_DENY`, `RI_PERMISSION_ALLOW_ONCE`, `RI_PERMISSION_ALLOW_PERSISTENT`, `RI_PERMISSION_DISMISS`).
- `profile_get_site_permission` and `profile_set_site_permission` read and update stored per-origin permissions (`RI_SITE_PERMISSION_ASK`, `RI_SITE_PERMISSION_ALLOW`, `RI_SITE_PERMISSION_BLOCK`).
- `profile_clear_site_data`, `profile_clear_site_cache`, and `profile_clear_site_cookies` clear origin storage and emit `RI_SITE_DATA_CLEARED` with `ri_site_data_scope`.
- `RI_DOWNLOAD_UPDATED` streams `ri_download_data` (`download_id`, `ri_download_state`, byte counts, target path, MIME type, file name). `download_pause`, `download_resume`, and `download_cancel` control active downloads. `profile_get_download_prefs` and `profile_set_download_prefs` read and configure the profile download directory and ask-where-to-save preference.
- `tab_save_page` writes the active document to disk in `RI_SAVE_PAGE_HTML_ONLY`, `RI_SAVE_PAGE_COMPLETE_HTML`, or `RI_SAVE_PAGE_MHTML` format.

### Native DevTools Hosting

- `tab_show_devtools`, `tab_close_devtools`, `tab_inspect_element_at`, `tab_is_devtools_open`, and `tab_devtools_action` (`RI_DEVTOOLS_ACTION_TOGGLE`, `SHOW`, `SHOW_CONSOLE`, `SHOW_NETWORK`, `SHOW_ELEMENTS`, `INSPECT`) control DevTools lifecycle and panel selection.
- `tab_get_devtools_state`, `tab_attach_devtools`, `tab_set_devtools_visible`, `tab_focus_devtools`, `tab_devtools_set_dock_side` (`RI_DEVTOOLS_DOCK_UNDOCKED`, `RIGHT`, `BOTTOM`, `LEFT`), and `tab_devtools_execute_edit_command` embed the DevTools view directly inside native client containers while reporting inspected content bounds via `ri_devtools_state`.

### Profile Services: Omnibar, Favicon Cache, and Paginated History

- **Omnibar (`omnibar_open`, `omnibar_close`, `omnibar_query`, `omnibar_cancel`, `omnibar_accept`)**: Profile-scoped asynchronous completion sessions. Queries accept UTF-8 text, a cursor byte offset at a Unicode scalar boundary, and an optional active tab. Snapshots (`ri_omnibar_snapshot`) carry monotonic `generation` numbers and `ri_omnibar_candidate` rows with destination URL, contents, description, `fill_into_edit`, `is_default`, `is_search`, `inline_autocompletion`, and `ri_omnibar_match_category` (`OTHER`, `URL`, `HISTORY`, `BOOKMARK`, `SEARCH`). `omnibar_accept` validates snapshot generation and navigates `target_tab` (or creates a new tab when `target_tab` is 0).
- **Favicon Cache (`favicon_open`, `favicon_close`, `favicon_query`, `favicon_cancel`)**: Independent asynchronous lookups against the profile's on-disk favicon database without network fetches or live tabs. `ri_favicon_result` returns `found=1` with borrowed PNG bytes or `found=0` on a cache miss. Live tabs also emit `RI_FAVICON_CHANGED` with `url` (icon URL), `page_url` (committed page URL), and borrowed PNG bytes (empty bytes clear the icon).
- **Paginated History (`history_open`, `history_close`, `history_query`, `history_cancel`, `profile_delete_history_url`, `profile_clear_history`)**: Queries profile browsing history in pages (`ri_history_page`, `ri_history_entry` with UTC microsecond timestamps) with optional text filtering and cursor pagination (`end_time_us`, `next_end_time_us`, `has_more`). `url_same_registrable_domain` compares two URLs against the Public Suffix List.

### MV3 Extensions

- Management: `profile_list_extensions` delivers `ri_extension_list` (`ri_extension_info` with ID, metadata, badge text/colors, `RI_EXTENSION_FLAG_*` bitmask, `pinned_index`, `ri_extension_site_access`, and PNG icon bytes). Profiles support pinning (`profile_set_extension_pinned`, `profile_move_pinned_extension`), enabling/disabling (`profile_set_extension_enabled`), uninstalling (`profile_uninstall_extension`), and installing unpacked directories or CRX archives (`profile_install_unpacked_extension`, `profile_install_crx_extension`).
- Actions and headless popups: `tab_invoke_extension_action` invokes an extension action and returns an opaque popup handle if a popup opens. `extension_popup_attach`, `extension_popup_detach`, `extension_popup_focus`, `extension_popup_close`, and `extension_popup_inspect` host popup views inside native popovers alongside `RI_EXTENSION_POPUP_OPENED`, `RESIZED`, and `CLOSED`.
- Action menus, prompts, and shortcuts: `tab_query_extension_action_menu`, `extension_action_menu_execute`, and `extension_action_menu_dismiss` present extension right-click menus using `ri_context_menu_item` trees. `extension_respond_prompt` answers `RI_EXTENSION_PROMPT_REQUESTED` (`INSTALL`, `UNINSTALL`, `BLOCKED`, `FRICTION`, `REENABLE`, `PERMISSIONS`, `RELOAD_PAGE`). `profile_list_extension_commands`, `profile_dispatch_extension_command`, and `profile_dispatch_extension_accelerator` expose and invoke `chrome.commands` bindings (`RI_KEY_MOD_*`).

### Async Batch Browser Import

`profile_import_history`, `profile_import_favicons`, `profile_import_extensions`, `profile_import_passwords`, `profile_import_cookies`, `profile_import_search_engines`, and `profile_import_autofill` accept structured arrays (`ri_import_*`) and report asynchronous completion counts (`imported_count`, `skipped_count`, `failed_count`, `status`) via `ri_import_callback` (`ri_import_result`).

### Web Platform Prompts and Controls

- **HTTP Authentication**: `RI_AUTH_REQUESTED` supplies `ri_auth_challenge_data` (origin, host, port, realm, scheme, `is_proxy`). Clients respond via `tab_respond_auth`.
- **JavaScript Dialogs and Beforeunload**: `RI_JS_DIALOG_REQUESTED` supplies `ri_js_dialog_data` (`ALERT`, `CONFIRM`, `PROMPT`, `BEFOREUNLOAD`). Clients respond via `tab_respond_js_dialog`. `tab_need_beforeunload` and `tab_dispatch_beforeunload` coordinate tab close confirmation and emit `RI_BEFOREUNLOAD_COMPLETED`.
- **Picture-in-Picture and Fullscreen**: `RI_PIP_STATE_CHANGED`, `tab_is_picture_in_picture`, `tab_exit_picture_in_picture`, `RI_FULLSCREEN_CHANGED`, and `tab_exit_fullscreen` track and exit HTML5 media states.
- **Password and Autofill Prompts**: `RI_PASSWORD_PROMPT_REQUESTED` delivers `ri_password_prompt_data` (`SAVE`, `UPDATE`, origin, username, `password_length` without exposing plaintext) answered via `tab_respond_password_prompt` (`DISMISS`, `SAVE_OR_UPDATE`, `NEVER`). `RI_AUTOFILL_PROMPT_REQUESTED` delivers `ri_autofill_prompt_data` (`SAVE_ADDRESS`, `UPDATE_ADDRESS`, `SAVE_CARD`, `SAVE_CVC`) answered via `tab_respond_autofill_prompt` (`DISMISS`, `ACCEPT`, `DECLINE`).

## Function Table (`ri_api_v2`)

The complete `ri_api_v2` dispatch table is defined in `sdk/include/riarc.h`. The table below summarizes each function group and its entry points.

| Group | Functions |
| :--- | :--- |
| Runtime and application | `get_info`, `set_event_callback`, `set_dock_menu_callback`, `request_quit` |
| Profiles and browsing data | `profile_open`, `profile_close`, `profile_delete_data`, `profile_get_site_permission`, `profile_set_site_permission`, `profile_clear_site_data`, `profile_clear_site_cache`, `profile_clear_site_cookies`, `profile_delete_history_url`, `profile_clear_history`, `profile_get_download_prefs`, `profile_set_download_prefs` |
| Window host | `window_register`, `window_unregister`, `window_set_active`, `window_sync_tabs` |
| Tab lifecycle and view | `tab_create`, `tab_close`, `tab_attach`, `tab_detach`, `tab_set_visible`, `tab_focus`, `tab_resign_focus`, `tab_wait_for_renderer`, `tab_is_focused_element_editable`, `tab_evaluate_javascript`, `tab_execute_edit_command` |
| Navigation, security, media | `tab_navigate`, `tab_stop`, `tab_reload`, `tab_back`, `tab_forward`, `tab_get_navigation_stack`, `tab_go_to_navigation_index`, `tab_get_security_info`, `tab_get_theme_color`, `tab_set_muted`, `tab_is_muted`, `tab_set_zoom`, `tab_get_zoom`, `tab_exit_fullscreen`, `tab_is_picture_in_picture`, `tab_exit_picture_in_picture`, `tab_save_page`, `url_same_registrable_domain` |
| Policy, find, menus, dialogs | `tab_respond_navigation_policy`, `tab_find`, `tab_stop_find`, `tab_context_menu_execute`, `tab_context_menu_dismiss`, `tab_respond_permission`, `download_cancel`, `download_pause`, `download_resume`, `tab_respond_auth`, `tab_respond_js_dialog`, `tab_need_beforeunload`, `tab_dispatch_beforeunload`, `tab_respond_color_chooser`, `tab_respond_password_prompt`, `tab_respond_autofill_prompt` |
| DevTools and capture | `tab_show_devtools`, `tab_close_devtools`, `tab_inspect_element_at`, `tab_is_devtools_open`, `tab_devtools_action`, `tab_get_devtools_state`, `tab_attach_devtools`, `tab_set_devtools_visible`, `tab_focus_devtools`, `tab_devtools_set_dock_side`, `tab_devtools_execute_edit_command`, `tab_capture_page`, `tab_cancel_capture` |
| Omnibar, favicon, history | `omnibar_open`, `omnibar_close`, `omnibar_query`, `omnibar_cancel`, `omnibar_accept`, `favicon_open`, `favicon_close`, `favicon_query`, `favicon_cancel`, `history_open`, `history_close`, `history_query`, `history_cancel` |
| MV3 extensions | `profile_list_extensions`, `profile_set_extension_pinned`, `profile_move_pinned_extension`, `profile_set_extension_enabled`, `profile_uninstall_extension`, `profile_install_unpacked_extension`, `profile_install_crx_extension`, `tab_invoke_extension_action`, `extension_popup_attach`, `extension_popup_detach`, `extension_popup_focus`, `extension_popup_close`, `extension_popup_inspect`, `tab_query_extension_action_menu`, `extension_action_menu_execute`, `extension_action_menu_dismiss`, `extension_respond_prompt`, `profile_list_extension_commands`, `profile_dispatch_extension_command`, `profile_dispatch_extension_accelerator` |
| Batch browser import | `profile_import_history`, `profile_import_favicons`, `profile_import_extensions`, `profile_import_passwords`, `profile_import_cookies`, `profile_import_search_engines`, `profile_import_autofill` |

## Threading and Memory Guarantees

1. Main UI thread invariant: Every API function and callback executes on the main UI thread. Calling an API function from another thread returns `RI_WRONG_THREAD`.
2. Borrowed payload lifetime: All strings, byte buffers (`favicon_png`, `png`, `icon_png`, `der`), and struct arrays passed to callbacks are borrowed until the callback returns. Clients copy any data retained beyond the callback.
3. Monotonic invalidation: Closing a tab, window, query session, or profile immediately invalidates its handle, cancels pending interactive requests, and suppresses queued events for that handle. Replacing the event callback advances the callback epoch and drops stale queued events.
4. Profile teardown order: `profile_close` returns `RI_BUSY` while any tab or registered window still belongs to that profile. `profile_delete_data` returns `RI_BUSY` while a profile with that key is open or opening.
