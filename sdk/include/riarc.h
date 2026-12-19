/*
 * riarc browser SDK public C ABI.
 * No Chromium headers are part of this interface.
 * Indentation standard: Real tabs (\t), 4-column tab width.
 */

#ifndef RIARC_SDK_H
#define RIARC_SDK_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define RI_API_VERSION_2 2u

typedef uint64_t ri_handle;

/* Status codes */
typedef enum ri_status {
	RI_OK = 0,
	RI_INVALID_ARGUMENT = 1,
	RI_INVALID_HANDLE = 2,
	RI_WRONG_THREAD = 3,
	RI_NOT_READY = 4,
	RI_BUSY = 5,
	RI_UNSUPPORTED = 6,
	RI_CANCELLED = 7,
	RI_FAILED = 8
} ri_status;

/* Event types */
typedef enum ri_event_type {
	/* Core lifecycle events */
	RI_PROFILE_READY = 1,
	RI_NAVIGATION_STARTED,
	RI_NAVIGATION_FINISHED,
	RI_TITLE_CHANGED,
	RI_SCRIPT_RESULT,
	RI_POPUP_CREATED,
	RI_RENDERER_TERMINATED,
	RI_CLOSE_REQUESTED,
	RI_APP_REOPEN_REQUESTED,
	RI_OPEN_URL_REQUESTED,
	RI_NEW_TAB_REQUESTED,
	RI_NEW_WINDOW_REQUESTED,

	/* Browser workflow events */
	RI_FAVICON_CHANGED = 100,
	RI_LOAD_PROGRESS_CHANGED,
	RI_NAV_STATE_CHANGED,
	RI_AUDIO_STATE_CHANGED,
	RI_NAVIGATION_POLICY_REQUESTED,
	RI_CONTEXT_MENU_REQUESTED,
	RI_PERMISSION_REQUESTED,
	RI_FIND_RESULT,
	RI_DOWNLOAD_UPDATED,
	RI_ZOOM_CHANGED,
	RI_RENDERER_UNRESPONSIVE,
	RI_RENDERER_RESPONSIVE,
	RI_DEVTOOLS_STATE_CHANGED,
	RI_DEVTOOLS_ACTIVATE_REQUESTED,
	RI_FULLSCREEN_CHANGED,
	RI_THEME_COLOR_CHANGED,
	RI_NAVIGATION_COMMITTED,
	RI_NAVIGATION_ABORTED,
	RI_PERMISSION_CANCELLED,
	RI_SITE_DATA_CLEARED,
	RI_HISTORY_CLEARED,
	RI_EXTENSIONS_CHANGED,
	RI_EXTENSION_POPUP_OPENED,
	RI_EXTENSION_POPUP_RESIZED,
	RI_EXTENSION_POPUP_CLOSED,
	RI_EXTENSION_PROMPT_REQUESTED,
	RI_EXTENSION_PROMPT_CANCELLED,
	RI_EXTENSION_INSTALL_COMPLETED,
	RI_EXTENSION_INSTALL_FAILED,
	RI_AUTH_REQUESTED,
	RI_AUTH_CANCELLED,
	RI_JS_DIALOG_REQUESTED,
	RI_JS_DIALOG_CANCELLED,
	RI_BEFOREUNLOAD_COMPLETED,
	RI_COLOR_CHOOSER_REQUESTED,
	RI_COLOR_CHOOSER_CANCELLED,
	RI_PIP_STATE_CHANGED,
	RI_PASSWORD_PROMPT_REQUESTED,
	RI_PASSWORD_PROMPT_CANCELLED,
	RI_AUTOFILL_PROMPT_REQUESTED,
	RI_AUTOFILL_PROMPT_CANCELLED
} ri_event_type;

/* Bit flags in ri_event.code for RI_NAV_STATE_CHANGED. */
enum { RI_NAV_CAN_GO_BACK = 1u << 0, RI_NAV_CAN_GO_FORWARD = 1u << 1, RI_NAV_IS_LOADING = 1u << 2 };

/* Renderer termination reason */
typedef enum ri_renderer_exit_reason {
	RI_RENDERER_EXIT_UNKNOWN = 0,
	RI_RENDERER_EXIT_NORMAL = 1,
	RI_RENDERER_EXIT_ABNORMAL = 2,
	RI_RENDERER_EXIT_CRASHED = 3,
	RI_RENDERER_EXIT_KILLED = 4,
	RI_RENDERER_EXIT_OUT_OF_MEMORY = 5,
	RI_RENDERER_EXIT_LAUNCH_FAILED = 6
} ri_renderer_exit_reason;

/* Navigation policy decisions (critical for Peek link interception) */
typedef enum ri_navigation_policy_decision {
	RI_NAV_DECISION_ALLOW = 0,
	RI_NAV_DECISION_CANCEL = 1,
	RI_NAV_DECISION_OPEN_IN_NEW_TAB = 2,
	RI_NAV_DECISION_OPEN_IN_PEEK = 3
} ri_navigation_policy_decision;

/* Permission types */
typedef enum ri_permission_type {
	RI_PERMISSION_GEOLOCATION = 1,
	RI_PERMISSION_NOTIFICATIONS,
	RI_PERMISSION_AUDIO_CAPTURE,
	RI_PERMISSION_VIDEO_CAPTURE,
	RI_PERMISSION_CLIPBOARD_READ_WRITE,
	RI_PERMISSION_DISPLAY_CAPTURE,
	RI_PERMISSION_AUTOMATIC_DOWNLOADS,
	RI_PERMISSION_MIDI_SYSEX,
	RI_PERMISSION_WINDOW_MANAGEMENT,
	RI_PERMISSION_IDLE_DETECTION,
	RI_PERMISSION_LOCAL_FONTS,
	RI_PERMISSION_KEYBOARD_LOCK,
	RI_PERMISSION_POINTER_LOCK,
	RI_PERMISSION_LOCAL_NETWORK,
	RI_PERMISSION_LOOPBACK_NETWORK,
	RI_PERMISSION_SENSORS,
	RI_PERMISSION_STORAGE_ACCESS
} ri_permission_type;

/* Permission decisions */
typedef enum ri_permission_decision {
	RI_PERMISSION_DENY = 0,
	RI_PERMISSION_ALLOW_ONCE = 1,
	RI_PERMISSION_ALLOW_PERSISTENT = 2,
	RI_PERMISSION_DISMISS = 3
} ri_permission_decision;

/* Site permission settings backed by Chromium HostContentSettingsMap */
typedef enum ri_site_permission_setting {
	RI_SITE_PERMISSION_ASK = 0,
	RI_SITE_PERMISSION_ALLOW = 1,
	RI_SITE_PERMISSION_BLOCK = 2
} ri_site_permission_setting;

/* Download states */
typedef enum ri_download_state {
	RI_DOWNLOAD_IN_PROGRESS = 0,
	RI_DOWNLOAD_COMPLETED = 1,
	RI_DOWNLOAD_CANCELLED = 2,
	RI_DOWNLOAD_FAILED = 3
} ri_download_state;

/* Site data clearing scopes reported in ri_event.boolean_flag for
 * RI_SITE_DATA_CLEARED. */
typedef enum ri_site_data_scope {
	RI_SITE_DATA_SCOPE_ALL = 0,
	RI_SITE_DATA_SCOPE_CACHE = 1,
	RI_SITE_DATA_SCOPE_COOKIES = 2
} ri_site_data_scope;

/* Capabilities flags */
enum {
	RI_CAP_NATIVE_VIEW = 1u << 0,
	RI_CAP_PERSISTENT_PROFILES = 1u << 1,
	RI_CAP_NAVIGATION = 1u << 2,
	RI_CAP_JAVASCRIPT = 1u << 3,
	RI_CAP_POPUP_CONTENTS = 1u << 4,
	RI_CAP_APPLICATION_EVENTS = 1u << 5,
	RI_CAP_FAVICON = 1u << 6,
	RI_CAP_AUDIO_MONITOR = 1u << 7,
	RI_CAP_MUTING = 1u << 8,
	RI_CAP_FIND_IN_PAGE = 1u << 9,
	RI_CAP_DOWNLOADS = 1u << 10,
	RI_CAP_PERMISSIONS = 1u << 11,
	RI_CAP_CONTEXT_MENU = 1u << 12,
	RI_CAP_DEVTOOLS = 1u << 13,
	RI_CAP_ZOOM = 1u << 14,
	RI_CAP_NAVIGATION_POLICY = 1u << 15,
	RI_CAP_SITE_DATA = 1u << 16,
	RI_CAP_HISTORY = 1u << 17,
	RI_CAP_HANG_MONITOR = 1u << 18,
	RI_CAP_PUBLIC_SUFFIX = 1u << 19,
	RI_CAP_DEVTOOLS_PANELS = 1u << 20,
	RI_CAP_PAGE_CAPTURE = 1u << 21,
	RI_CAP_SECURITY_INFO = 1u << 22,
	RI_CAP_NAVIGATION_STACK = 1u << 23,
	RI_CAP_DEVTOOLS_HOSTING = 1u << 24,
	RI_CAP_PERMISSION_DISMISS = 1u << 25,
	RI_CAP_THEME_COLOR = 1u << 26,
	RI_CAP_OMNIBAR_METADATA = 1u << 27,
	RI_CAP_CAPTURE_RESIZE = 1u << 28,
	RI_CAP_DOCK_MENU = 1u << 29,
	RI_CAP_WINDOW_HOST = 1u << 30
};

/* Extended 64-bit capability flags (bits 31+). */
#define RI_CAP_NAVIGATION_LIFECYCLE (UINT64_C(1) << 31)
#define RI_CAP_EDITABLE_STATE (UINT64_C(1) << 32)
#define RI_CAP_EXTENSIONS (UINT64_C(1) << 33)
#define RI_CAP_EXTENSION_COMMANDS (UINT64_C(1) << 34)
#define RI_CAP_EXTENSION_OMNIBOX (UINT64_C(1) << 35)
#define RI_CAP_UNLIMITED_HISTORY (UINT64_C(1) << 36)
#define RI_CAP_BROWSER_IMPORT (UINT64_C(1) << 37)
#define RI_CAP_HTTP_AUTH (UINT64_C(1) << 38)
#define RI_CAP_JS_DIALOGS (UINT64_C(1) << 39)
#define RI_CAP_COLOR_CHOOSER (UINT64_C(1) << 40)
#define RI_CAP_PICTURE_IN_PICTURE (UINT64_C(1) << 41)
#define RI_CAP_SAVE_PAGE (UINT64_C(1) << 42)
#define RI_CAP_DOWNLOAD_PREFS (UINT64_C(1) << 43)
#define RI_CAP_PASSWORD_PROMPTS (UINT64_C(1) << 44)
#define RI_CAP_AUTOFILL_PROMPTS (UINT64_C(1) << 45)

typedef struct ri_sdk_info {
	uint32_t struct_size;
	uint32_t api_version;
	uint64_t capabilities;
	const char *engine;
	const char *engine_version;
	const char *engine_revision;
} ri_sdk_info;

/* Actions executable against an active RI_CONTEXT_MENU_REQUESTED request_id. */
typedef enum ri_context_menu_action {
	RI_CONTEXT_ACTION_NONE = 0,
	RI_CONTEXT_ACTION_BACK = 1,
	RI_CONTEXT_ACTION_FORWARD = 2,
	RI_CONTEXT_ACTION_RELOAD = 3,
	RI_CONTEXT_ACTION_OPEN_LINK_CURRENT_TAB = 4,
	RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB = 5,
	RI_CONTEXT_ACTION_COPY_LINK_ADDRESS = 6,
	RI_CONTEXT_ACTION_COPY_IMAGE_ADDRESS = 7,
	RI_CONTEXT_ACTION_UNDO = 8,
	RI_CONTEXT_ACTION_REDO = 9,
	RI_CONTEXT_ACTION_CUT = 10,
	RI_CONTEXT_ACTION_COPY = 11,
	RI_CONTEXT_ACTION_PASTE = 12,
	RI_CONTEXT_ACTION_PASTE_AND_MATCH_STYLE = 13,
	RI_CONTEXT_ACTION_DELETE = 14,
	RI_CONTEXT_ACTION_SELECT_ALL = 15,
	RI_CONTEXT_ACTION_OPEN_IMAGE_NEW_TAB = 16,
	RI_CONTEXT_ACTION_LOOK_UP = 17,
	RI_CONTEXT_ACTION_SEARCH_WEB = 18,
	RI_CONTEXT_ACTION_COPY_LINK_TO_HIGHLIGHT = 19,
	RI_CONTEXT_ACTION_PRINT = 20,
	RI_CONTEXT_ACTION_INSPECT = 21,
	RI_CONTEXT_ACTION_DYNAMIC = 22,
	RI_CONTEXT_ACTION_SAVE_IMAGE_AS = 23,
	RI_CONTEXT_ACTION_COPY_IMAGE = 24,
	RI_CONTEXT_ACTION_SAVE_LINK_AS = 25,
	RI_CONTEXT_ACTION_SAVE_MEDIA_AS = 26,
	RI_CONTEXT_ACTION_MEDIA_PLAY_PAUSE = 27,
	RI_CONTEXT_ACTION_MEDIA_MUTE = 28,
	RI_CONTEXT_ACTION_MEDIA_LOOP = 29,
	RI_CONTEXT_ACTION_MEDIA_CONTROLS = 30,
	RI_CONTEXT_ACTION_OPEN_MEDIA_NEW_TAB = 31,
	RI_CONTEXT_ACTION_MEDIA_TOGGLE_PIP = 32,
	RI_CONTEXT_ACTION_REPLACE_MISSPELLING = 33,
	RI_CONTEXT_ACTION_ADD_TO_DICTIONARY = 34,
	RI_CONTEXT_ACTION_RELOAD_FRAME = 35,
	RI_CONTEXT_ACTION_VIEW_FRAME_SOURCE = 36,
	RI_CONTEXT_ACTION_VIEW_PAGE_SOURCE = 37
} ri_context_menu_action;

/* Bit flags in ri_context_menu_data.flags. */
enum {
	RI_CONTEXT_FLAG_EDITABLE = 1u << 0,
	RI_CONTEXT_FLAG_CAN_UNDO = 1u << 1,
	RI_CONTEXT_FLAG_CAN_REDO = 1u << 2,
	RI_CONTEXT_FLAG_CAN_CUT = 1u << 3,
	RI_CONTEXT_FLAG_CAN_COPY = 1u << 4,
	RI_CONTEXT_FLAG_CAN_PASTE = 1u << 5,
	RI_CONTEXT_FLAG_CAN_OPEN_IMAGE = 1u << 6,
	RI_CONTEXT_FLAG_CAN_LOOK_UP = 1u << 7,
	RI_CONTEXT_FLAG_CAN_SEARCH_WEB = 1u << 8,
	RI_CONTEXT_FLAG_CAN_COPY_LINK_TO_HIGHLIGHT = 1u << 9,
	RI_CONTEXT_FLAG_CAN_PRINT = 1u << 10,
	RI_CONTEXT_FLAG_CAN_INSPECT = 1u << 11,
	RI_CONTEXT_FLAG_CAN_SAVE_IMAGE = 1u << 12,
	RI_CONTEXT_FLAG_CAN_COPY_IMAGE = 1u << 13,
	RI_CONTEXT_FLAG_CAN_SAVE_LINK = 1u << 14,
	RI_CONTEXT_FLAG_CAN_SAVE_MEDIA = 1u << 15,
	RI_CONTEXT_FLAG_IS_MEDIA = 1u << 16,
	RI_CONTEXT_FLAG_MEDIA_IS_VIDEO = 1u << 17,
	RI_CONTEXT_FLAG_MEDIA_IS_AUDIO = 1u << 18,
	RI_CONTEXT_FLAG_MEDIA_PAUSED = 1u << 19,
	RI_CONTEXT_FLAG_MEDIA_MUTED = 1u << 20,
	RI_CONTEXT_FLAG_MEDIA_LOOP = 1u << 21,
	RI_CONTEXT_FLAG_MEDIA_CONTROLS = 1u << 22,
	RI_CONTEXT_FLAG_MEDIA_CAN_LOOP = 1u << 23,
	RI_CONTEXT_FLAG_MEDIA_CAN_TOGGLE_CONTROLS = 1u << 24,
	RI_CONTEXT_FLAG_MEDIA_CAN_PIP = 1u << 25,
	RI_CONTEXT_FLAG_MEDIA_IS_PIP = 1u << 26,
	RI_CONTEXT_FLAG_MEDIA_IN_ERROR = 1u << 27,
	RI_CONTEXT_FLAG_IS_SUBFRAME = 1u << 28,
	RI_CONTEXT_FLAG_CAN_VIEW_SOURCE = 1u << 29,
	RI_CONTEXT_FLAG_SPELLCHECK_ENABLED = 1u << 30
};

/* Dynamic context menu item types for extension and provider-supplied menus. */
typedef enum ri_context_menu_item_type {
	RI_CONTEXT_ITEM_COMMAND = 0,
	RI_CONTEXT_ITEM_CHECK = 1,
	RI_CONTEXT_ITEM_RADIO = 2,
	RI_CONTEXT_ITEM_SEPARATOR = 3,
	RI_CONTEXT_ITEM_SUBMENU = 4
} ri_context_menu_item_type;

typedef struct ri_context_menu_item ri_context_menu_item;
struct ri_context_menu_item {
	int32_t command_id;
	ri_context_menu_item_type type;
	const char *label;
	int32_t enabled;
	int32_t checked;
	const uint8_t *icon_png;
	size_t icon_png_size;
	const ri_context_menu_item *children;
	size_t child_count;
};

/* Context menu request payload. Coordinates are DIPs relative to the top-left of the web view. */
typedef struct ri_context_menu_data {
	int32_t x;
	int32_t y;
	uint64_t flags;
	const char *link_url;
	const char *src_url;
	const char *selection_text;
	const char *search_provider_name;
	const ri_context_menu_item *dynamic_items;
	size_t dynamic_item_count;
	/* Extended v2 fields (appended for ABI compatibility). */
	uint32_t struct_size;
	const char *page_url;
	const char *frame_url;
	const char *misspelled_word;
	const char *const *dictionary_suggestions;
	size_t dictionary_suggestion_count;
} ri_context_menu_data;

/* Find in page result payload */
typedef struct ri_find_data {
	uint64_t request_id;
	int32_t number_of_matches;
	int32_t active_match_ordinal;
	int32_t final_update;
} ri_find_data;

/* Download update payload */
typedef struct ri_download_data {
	uint64_t download_id;
	ri_download_state state;
	int64_t received_bytes;
	int64_t total_bytes;
	const char *target_path;
	const char *mime_type;
	const char *file_name;
} ri_download_data;

/* Native DevTools hosting dock side */
typedef enum ri_devtools_dock_side {
	RI_DEVTOOLS_DOCK_UNDOCKED = 0,
	RI_DEVTOOLS_DOCK_RIGHT = 1,
	RI_DEVTOOLS_DOCK_BOTTOM = 2,
	RI_DEVTOOLS_DOCK_LEFT = 3
} ri_devtools_dock_side;

/* Native DevTools hosting state payload (for tab_get_devtools_state and
 * RI_DEVTOOLS_STATE_CHANGED). Geometry fields are in DIPs relative to the
 * DevTools host container's top-left origin. */
typedef struct ri_devtools_state {
	uint32_t struct_size;
	int32_t is_open;
	int32_t is_docked;
	ri_devtools_dock_side dock_side;
	int32_t has_toolbox;
	int32_t has_inspected_bounds;
	int32_t hide_inspected_contents;
	int32_t inspected_x;
	int32_t inspected_y;
	int32_t inspected_width;
	int32_t inspected_height;
} ri_devtools_state;

/* Page theme and main-frame background color payload (for tab_get_theme_color
 * and RI_THEME_COLOR_CHANGED). Channels are sRGB 0..255.
 * Effective resolved color fields (has_color, r, g, b, a) prefer the page's
 * <meta name="theme-color"> when present with non-zero alpha, otherwise falling
 * back to the main-frame background color. */
typedef struct ri_theme_color {
	uint32_t struct_size;
	int32_t has_color;
	uint8_t r;
	uint8_t g;
	uint8_t b;
	uint8_t a;
	int32_t has_theme_color;
	uint8_t theme_r;
	uint8_t theme_g;
	uint8_t theme_b;
	uint8_t theme_a;
	int32_t has_background_color;
	uint8_t background_r;
	uint8_t background_g;
	uint8_t background_b;
	uint8_t background_a;
} ri_theme_color;

/* Navigation commit/abort detail payload (for RI_NAVIGATION_COMMITTED and
 * RI_NAVIGATION_ABORTED). */
typedef struct ri_navigation_data {
	uint32_t struct_size;
	uint64_t document_epoch;
	int32_t is_same_document;
	int32_t is_error_page;
	int32_t net_error_code;
} ri_navigation_data;

/* Headless extension popup state payload (for RI_EXTENSION_POPUP_OPENED,
 * RI_EXTENSION_POPUP_RESIZED, and RI_EXTENSION_POPUP_CLOSED). */
typedef struct ri_extension_popup_data {
	uint32_t struct_size;
	ri_handle popup;
	const char *extension_id;
	int32_t width;
	int32_t height;
} ri_extension_popup_data;

/* Extension prompt dialog kinds routed through RI_EXTENSION_PROMPT_REQUESTED. */
typedef enum ri_extension_prompt_kind {
	RI_EXTENSION_PROMPT_INSTALL = 1,
	RI_EXTENSION_PROMPT_UNINSTALL = 2,
	RI_EXTENSION_PROMPT_BLOCKED = 3,
	RI_EXTENSION_PROMPT_FRICTION = 4,
	RI_EXTENSION_PROMPT_REENABLE = 5,
	RI_EXTENSION_PROMPT_PERMISSIONS = 6,
	RI_EXTENSION_PROMPT_RELOAD_PAGE = 7
} ri_extension_prompt_kind;

/* Decisions passed to extension_respond_prompt. */
typedef enum ri_extension_prompt_decision {
	RI_EXTENSION_PROMPT_CANCEL = 0,
	RI_EXTENSION_PROMPT_ACCEPT = 1,
	RI_EXTENSION_PROMPT_ACCEPT_WITH_OPTION = 2
} ri_extension_prompt_decision;

/* Structured extension install/uninstall/blocked/friction prompt payload.
 * All strings and arrays are borrowed for the duration of the event callback. */
typedef struct ri_extension_prompt_data {
	uint32_t struct_size;
	ri_extension_prompt_kind kind;
	const char *extension_id;
	const char *extension_name;
	const char *extension_version;
	const char *title;
	const char *message;
	const char *accept_label;
	const char *cancel_label;
	const char *permissions_heading;
	const char *const *permission_warnings;
	size_t permission_warning_count;
	const uint8_t *icon_png;
	size_t icon_png_size;
	int32_t show_checkbox;
	const char *checkbox_label;
} ri_extension_prompt_data;

/* HTTP Basic / Digest / Proxy authentication challenge payload for
 * RI_AUTH_REQUESTED. All strings are borrowed for the duration of the callback. */
typedef struct ri_auth_challenge_data {
	uint32_t struct_size;
	const char *origin;
	const char *host;
	int32_t port;
	const char *realm;
	const char *scheme;
	int32_t is_proxy;
} ri_auth_challenge_data;

/* JavaScript dialog types routed through RI_JS_DIALOG_REQUESTED. */
typedef enum ri_js_dialog_type {
	RI_JS_DIALOG_ALERT = 0,
	RI_JS_DIALOG_CONFIRM = 1,
	RI_JS_DIALOG_PROMPT = 2,
	RI_JS_DIALOG_BEFOREUNLOAD = 3
} ri_js_dialog_type;

/* JavaScript dialog payload for RI_JS_DIALOG_REQUESTED. Strings are borrowed
 * for the duration of the callback. */
typedef struct ri_js_dialog_data {
	uint32_t struct_size;
	ri_js_dialog_type type;
	const char *message;
	const char *default_prompt_text;
	int32_t is_reload;
} ri_js_dialog_data;

/* Initial color payload for RI_COLOR_CHOOSER_REQUESTED. Channels are sRGB 0..255. */
typedef struct ri_color_chooser_data {
	uint32_t struct_size;
	uint8_t r;
	uint8_t g;
	uint8_t b;
	uint8_t a;
} ri_color_chooser_data;

/* Web page save format for tab_save_page. */
typedef enum ri_save_page_type {
	RI_SAVE_PAGE_HTML_ONLY = 0,
	RI_SAVE_PAGE_COMPLETE_HTML = 1,
	RI_SAVE_PAGE_MHTML = 2
} ri_save_page_type;

/* Password prompt kinds routed through RI_PASSWORD_PROMPT_REQUESTED. */
typedef enum ri_password_prompt_kind {
	RI_PASSWORD_PROMPT_SAVE = 0,
	RI_PASSWORD_PROMPT_UPDATE = 1
} ri_password_prompt_kind;

/* Decisions passed to tab_respond_password_prompt. */
typedef enum ri_password_prompt_decision {
	RI_PASSWORD_PROMPT_DISMISS = 0,
	RI_PASSWORD_PROMPT_SAVE_OR_UPDATE = 1,
	RI_PASSWORD_PROMPT_NEVER = 2
} ri_password_prompt_decision;

/* Password save/update prompt payload for RI_PASSWORD_PROMPT_REQUESTED.
 * Strings are UTF-8 and borrowed for the duration of the callback.
 * password is left empty by the SDK; password_length reports the code-point
 * length so hosts can render masked bullets without retaining plaintext. */
typedef struct ri_password_prompt_data {
	uint32_t struct_size;
	ri_password_prompt_kind kind;
	const char *origin;
	const char *username;
	const char *password;
	int32_t can_never_save;
	uint32_t password_length;
} ri_password_prompt_data;

/* Autofill prompt kinds routed through RI_AUTOFILL_PROMPT_REQUESTED. */
typedef enum ri_autofill_prompt_kind {
	RI_AUTOFILL_PROMPT_SAVE_ADDRESS = 0,
	RI_AUTOFILL_PROMPT_UPDATE_ADDRESS = 1,
	RI_AUTOFILL_PROMPT_SAVE_CARD = 2,
	RI_AUTOFILL_PROMPT_SAVE_CVC = 3
} ri_autofill_prompt_kind;

/* Decisions passed to tab_respond_autofill_prompt. */
typedef enum ri_autofill_prompt_decision {
	RI_AUTOFILL_PROMPT_DISMISS = 0,
	RI_AUTOFILL_PROMPT_ACCEPT = 1,
	RI_AUTOFILL_PROMPT_DECLINE = 2
} ri_autofill_prompt_decision;

/* Autofill address/payment card prompt payload for RI_AUTOFILL_PROMPT_REQUESTED.
 * All strings are UTF-8 and borrowed for the duration of the callback.
 * Address fields are populated for SAVE_ADDRESS / UPDATE_ADDRESS; card fields
 * are populated for SAVE_CARD / SAVE_CVC. */
typedef struct ri_autofill_prompt_data {
	uint32_t struct_size;
	ri_autofill_prompt_kind kind;
	const char *title;
	const char *summary;
	const char *detail;
	const char *accept_label;
	const char *decline_label;
	const char *full_name;
	const char *street_address;
	const char *city;
	const char *state;
	const char *postal_code;
	const char *country_code;
	const char *phone_number;
	const char *email_address;
	const char *card_holder_name;
	const char *card_last_four;
	const char *card_network;
	int32_t card_exp_month;
	int32_t card_exp_year;
	int32_t is_upload_save;
} ri_autofill_prompt_data;

/* Comprehensive event structure */
typedef struct ri_event {
	uint32_t struct_size;
	ri_event_type type;
	ri_handle profile;
	ri_handle tab;
	ri_handle related_tab;
	uint64_t request_id;
	int32_t code;
	const char *text;
	const char *url;

	/* Extended v2 event properties */
	double progress;
	int32_t boolean_flag;
	const ri_context_menu_data *context_menu;
	const ri_find_data *find_result;
	const ri_download_data *download;

	/* Borrowed PNG bytes for RI_FAVICON_CHANGED. Empty data clears the icon. */
	const uint8_t *favicon_png;
	size_t favicon_png_size;

	/* Borrowed DevTools hosting state for RI_DEVTOOLS_STATE_CHANGED and
	 * RI_DEVTOOLS_ACTIVATE_REQUESTED. */
	const ri_devtools_state *devtools;

	/* Borrowed page theme and background color for RI_THEME_COLOR_CHANGED. */
	const ri_theme_color *theme_color;

	/* Borrowed navigation commit/abort detail for RI_NAVIGATION_COMMITTED and
	 * RI_NAVIGATION_ABORTED. */
	const ri_navigation_data *navigation;

	/* Borrowed committed page URL for RI_FAVICON_CHANGED (while url carries the
	 * icon URL). */
	const char *page_url;

	/* Borrowed headless extension popup state for RI_EXTENSION_POPUP_OPENED,
	 * RI_EXTENSION_POPUP_RESIZED, and RI_EXTENSION_POPUP_CLOSED. */
	const ri_extension_popup_data *extension_popup;

	/* Borrowed structured extension prompt data for
	 * RI_EXTENSION_PROMPT_REQUESTED. */
	const ri_extension_prompt_data *extension_prompt;

	/* Borrowed HTTP authentication challenge data for RI_AUTH_REQUESTED. */
	const ri_auth_challenge_data *auth_challenge;

	/* Borrowed JavaScript dialog data for RI_JS_DIALOG_REQUESTED. */
	const ri_js_dialog_data *js_dialog;

	/* Borrowed initial color data for RI_COLOR_CHOOSER_REQUESTED. */
	const ri_color_chooser_data *color_chooser;

	/* Borrowed password save/update prompt data for RI_PASSWORD_PROMPT_REQUESTED. */
	const ri_password_prompt_data *password_prompt;

	/* Borrowed autofill address/card prompt data for RI_AUTOFILL_PROMPT_REQUESTED. */
	const ri_autofill_prompt_data *autofill_prompt;
} ri_event;

typedef void (*ri_event_callback)(void *context, const ri_event *event);

/* macOS Dock menu provider callback. Returns a +1 retained NSMenu* cast to
 * void* (for example via CFBridgingRetain or Unmanaged.passRetained) whose
 * ownership transfers to the SDK, or NULL to let AppKit supply the standard
 * macOS Dock menu. */
typedef void *(*ri_dock_menu_callback)(void *context);

/*
 * ABI v2 Function Table:
 * Unsupported optional operations are NULL. Check capabilities before use.
 */
/* Match source/category classification for omnibar candidates. */
typedef enum ri_omnibar_match_category {
	RI_OMNIBAR_CATEGORY_OTHER = 0,
	RI_OMNIBAR_CATEGORY_URL = 1,
	RI_OMNIBAR_CATEGORY_HISTORY = 2,
	RI_OMNIBAR_CATEGORY_BOOKMARK = 3,
	RI_OMNIBAR_CATEGORY_SEARCH = 4
} ri_omnibar_match_category;

/* Completion strings and arrays are UTF-8 and borrowed during callbacks.
 * Candidate IDs belong to the latest delivered snapshot of the current query.
 * inline_autocompletion and category are available when RI_CAP_OMNIBAR_METADATA
 * is set and ri_omnibar_snapshot.candidate_struct_size >= sizeof(ri_omnibar_candidate).
 */
typedef struct ri_omnibar_candidate {
	uint64_t candidate_id;
	const char *url;
	const char *contents;
	const char *description;
	const char *fill_into_edit;
	int32_t is_default;
	int32_t is_search;
	const char *inline_autocompletion;
	ri_omnibar_match_category category;
} ri_omnibar_candidate;
typedef struct ri_omnibar_snapshot {
	ri_handle session;
	uint64_t request_id;
	uint64_t generation;
	const ri_omnibar_candidate *candidates;
	size_t count;
	int32_t done;
	uint32_t struct_size;
	uint32_t candidate_struct_size;
} ri_omnibar_snapshot;
typedef void (*ri_omnibar_callback)(void *context, const ri_omnibar_snapshot *snapshot);

/* Result of a profile favicon cache lookup. Strings and bytes are borrowed for
 * the duration of the callback. found=0 reports a cache miss, not a failure. */
typedef struct ri_favicon_result {
	uint32_t struct_size;
	ri_handle session;
	uint64_t request_id;
	const char *page_url;
	const char *icon_url;
	const uint8_t *png;
	size_t png_size;
	int32_t found;
} ri_favicon_result;
typedef void (*ri_favicon_callback)(void *context, const ri_favicon_result *result);

/* History entry delivered in a paginated history query page. Strings are UTF-8
 * and borrowed for the duration of the callback. visit_time_us is Unix epoch
 * microseconds (UTC). */
typedef struct ri_history_entry {
	const char *url;
	const char *title;
	int64_t visit_time_us;
	int32_t visit_count;
} ri_history_entry;

/* Paginated result page from a profile history query. Arrays and strings are
 * borrowed for the duration of the callback. When has_more is non-zero, pass
 * next_end_time_us as end_time_us on the next history_query call to fetch older
 * entries. */
typedef struct ri_history_page {
	uint32_t struct_size;
	ri_handle session;
	uint64_t request_id;
	const ri_history_entry *entries;
	size_t count;
	int64_t next_end_time_us;
	int32_t has_more;
} ri_history_page;
typedef void (*ri_history_callback)(void *context, const ri_history_page *page);

/* Targeted DevTools actions */
typedef enum ri_devtools_action {
	RI_DEVTOOLS_ACTION_TOGGLE = 0,
	RI_DEVTOOLS_ACTION_SHOW = 1,
	RI_DEVTOOLS_ACTION_SHOW_CONSOLE = 2,
	RI_DEVTOOLS_ACTION_SHOW_NETWORK = 3,
	RI_DEVTOOLS_ACTION_SHOW_ELEMENTS = 4,
	RI_DEVTOOLS_ACTION_INSPECT = 5
} ri_devtools_action;

/* Permission-free page capture modes */
typedef enum ri_capture_mode {
	RI_CAPTURE_VIEWPORT = 0,
	RI_CAPTURE_FULL_PAGE = 1,
	RI_CAPTURE_PORTRAIT = 2
} ri_capture_mode;

/* Request options for tab_capture_page. Zero-initialize and set
 * struct_size = sizeof(ri_capture_options).
 * For RI_CAPTURE_VIEWPORT, positive clip_width and clip_height capture a
 * sub-rectangle in view-local DIPs; zero captures the entire visible viewport.
 * For RI_CAPTURE_VIEWPORT, when RI_CAP_CAPTURE_RESIZE is set and struct_size
 * includes target_pixel_width/height, positive target_pixel_width and
 * target_pixel_height request GPU-side downscaling to those pixel dimensions;
 * zero captures native resolution.
 * For RI_CAPTURE_PORTRAIT, portrait_width/height default to 390x844 CSS DIPs
 * when 0, and device_scale_factor <= 0 uses the current display scale. */
typedef struct ri_capture_options {
	uint32_t struct_size;
	ri_capture_mode mode;
	double clip_x;
	double clip_y;
	double clip_width;
	double clip_height;
	int32_t portrait_width;
	int32_t portrait_height;
	double device_scale_factor;
	int32_t target_pixel_width;
	int32_t target_pixel_height;
} ri_capture_options;

/* Async page capture result. png bytes are borrowed for the duration of the
 * callback. pixel_width and pixel_height report the encoded PNG dimensions. */
typedef struct ri_capture_result {
	uint32_t struct_size;
	ri_handle tab;
	uint64_t request_id;
	ri_status status;
	const uint8_t *png;
	size_t png_size;
	int32_t pixel_width;
	int32_t pixel_height;
} ri_capture_result;
typedef void (*ri_capture_callback)(void *context, const ri_capture_result *result);

/* Authoritative connection security state for a tab's active NavigationEntry */
typedef enum ri_security_state {
	RI_SECURITY_STATE_LOCAL = 0,
	RI_SECURITY_STATE_SECURE = 1,
	RI_SECURITY_STATE_MIXED = 2,
	RI_SECURITY_STATE_INSECURE = 3
} ri_security_state;

/* Single DER-encoded X.509 certificate in a chain (borrowed during callback). */
typedef struct ri_der_certificate {
	const uint8_t *der;
	size_t der_size;
} ri_der_certificate;

/* Authoritative TLS and certificate info for the active NavigationEntry.
 * All pointers are borrowed for the duration of the synchronous callback.
 * certificates[0] is the leaf certificate followed by any intermediates.
 * valid_start_us and valid_expiry_us are Unix epoch microseconds (UTC) or 0. */
typedef struct ri_security_info {
	uint32_t struct_size;
	ri_security_state state;
	int32_t has_cert_error;
	int32_t has_mixed_content;
	uint32_t cert_status;
	const char *subject_name;
	const char *issuer_name;
	int64_t valid_start_us;
	int64_t valid_expiry_us;
	const ri_der_certificate *certificates;
	size_t cert_count;
} ri_security_info;
typedef void (*ri_security_info_callback)(void *context, const ri_security_info *info);

/* Single entry in a tab's authoritative NavigationController history stack.
 * Strings are UTF-8 and borrowed for the duration of the synchronous callback. */
typedef struct ri_navigation_entry {
	int32_t index;
	const char *title;
	const char *url;
} ri_navigation_entry;

/* Snapshot of a tab's NavigationController back/forward stack. Arrays and
 * strings are borrowed for the duration of the synchronous callback. */
typedef struct ri_navigation_stack {
	uint32_t struct_size;
	int32_t current_index;
	const ri_navigation_entry *entries;
	size_t entry_count;
} ri_navigation_stack;
typedef void (*ri_navigation_stack_callback)(void *context, const ri_navigation_stack *stack);

/* Extension per-site access level on the active tab. */
typedef enum ri_extension_site_access {
	RI_EXTENSION_SITE_ACCESS_NONE = 0,
	RI_EXTENSION_SITE_ACCESS_ON_CLICK = 1,
	RI_EXTENSION_SITE_ACCESS_ON_SITE = 2,
	RI_EXTENSION_SITE_ACCESS_ON_ALL_SITES = 3
} ri_extension_site_access;

/* Bit flags in ri_extension_info.flags. */
enum {
	RI_EXTENSION_FLAG_ENABLED = 1u << 0,
	RI_EXTENSION_FLAG_PINNED = 1u << 1,
	RI_EXTENSION_FLAG_CAN_PIN = 1u << 2,
	RI_EXTENSION_FLAG_FROM_WEBSTORE = 1u << 3,
	RI_EXTENSION_FLAG_UNPACKED = 1u << 4,
	RI_EXTENSION_FLAG_HAS_OPTIONS_PAGE = 1u << 5,
	RI_EXTENSION_FLAG_HAS_POPUP = 1u << 6,
	RI_EXTENSION_FLAG_ACTION_ENABLED = 1u << 7,
	RI_EXTENSION_FLAG_WANTS_TO_RUN = 1u << 8,
	RI_EXTENSION_FLAG_CAN_UNINSTALL = 1u << 9,
	RI_EXTENSION_FLAG_FORCE_PINNED = 1u << 10
};

/* Extension snapshot entry for profile_list_extensions.
 * Colors are 32-bit ARGB (0xAARRGGBB); 0 indicates unset/default.
 * pinned_index is 0-based within the profile's pinned order, or -1 if unpinned.
 * All pointers are borrowed for the duration of the synchronous callback. */
typedef struct ri_extension_info {
	uint32_t struct_size;
	const char *extension_id;
	const char *name;
	const char *short_name;
	const char *version;
	const char *description;
	const char *homepage_url;
	const char *action_title;
	const char *badge_text;
	uint32_t badge_text_color;
	uint32_t badge_background_color;
	uint32_t flags;
	int32_t pinned_index;
	ri_extension_site_access site_access;
	const uint8_t *icon_png;
	size_t icon_png_size;
} ri_extension_info;

typedef struct ri_extension_list {
	uint32_t struct_size;
	uint32_t item_struct_size;
	const ri_extension_info *items;
	size_t count;
} ri_extension_list;
typedef void (*ri_extension_list_callback)(void *context, const ri_extension_list *list);

/* Native extension action right-click menu snapshot. Reuses ri_context_menu_item
 * trees; execute or dismiss using request_id. */
typedef struct ri_extension_action_menu {
	uint32_t struct_size;
	uint64_t request_id;
	const char *extension_id;
	const ri_context_menu_item *items;
	size_t item_count;
} ri_extension_action_menu;
typedef void (*ri_extension_action_menu_callback)(void *context,
												  const ri_extension_action_menu *menu);

/* Modifier bitmask for extension keyboard commands and accelerator dispatch. */
enum {
	RI_KEY_MOD_SHIFT = 1u << 0,
	RI_KEY_MOD_CONTROL = 1u << 1,
	RI_KEY_MOD_ALT = 1u << 2,
	RI_KEY_MOD_COMMAND = 1u << 3
};

/* Per-profile extension keyboard command entry (chrome.commands). */
typedef struct ri_extension_command {
	uint32_t struct_size;
	const char *extension_id;
	const char *command_name;
	const char *description;
	const char *shortcut;
	int32_t is_active;
	int32_t is_global;
	int32_t is_action_command;
	int32_t key_code;
	uint32_t modifiers;
} ri_extension_command;

typedef struct ri_extension_command_list {
	uint32_t struct_size;
	uint32_t item_struct_size;
	const ri_extension_command *items;
	size_t count;
} ri_extension_command_list;
typedef void (*ri_extension_command_list_callback)(void *context,
												   const ri_extension_command_list *list);

/* Async completion result for profile-scoped batch import operations. */
typedef struct ri_import_result {
	uint32_t struct_size;
	ri_handle profile;
	uint64_t request_id;
	ri_status status;
	uint32_t imported_count;
	uint32_t skipped_count;
	uint32_t failed_count;
} ri_import_result;
typedef void (*ri_import_callback)(void *context, const ri_import_result *result);

/* Visit transition hint for ri_import_history_entry. Defaults to a normal link
 * visit so a URL's cumulative typed_count does not turn every historical visit
 * into a typed omnibox visit. */
typedef enum ri_history_visit_transition {
	RI_HISTORY_VISIT_DEFAULT = 0,
	RI_HISTORY_VISIT_LINK = 1,
	RI_HISTORY_VISIT_TYPED = 2
} ri_history_visit_transition;

/* Single browsing history visit to import into a profile.
 * visit_time_us is Unix epoch microseconds (UTC) and may be older than 90 days. */
typedef struct ri_import_history_entry {
	uint32_t struct_size;
	const char *url;
	const char *title;
	int64_t visit_time_us;
	int32_t visit_count;
	int32_t typed_count;
	int32_t hidden;
	ri_history_visit_transition transition;
} ri_import_history_entry;

/* Single page favicon to import into Chromium's on-disk FaviconService.
 * image_bytes may be PNG, ICO, JPEG, WebP, or GIF; the SDK decodes and
 * re-encodes into crisp favicon bitmaps. icon_url may be NULL or empty to
 * default to "<origin>/favicon.ico". */
typedef struct ri_import_favicon_entry {
	uint32_t struct_size;
	const char *page_url;
	const char *icon_url;
	const uint8_t *image_bytes;
	size_t image_bytes_size;
} ri_import_favicon_entry;

/* Single Chrome Web Store extension entry to queue for import into a profile.
 * extension_id must be a valid 32-character Chrome extension ID.
 * update_url may be NULL or empty to use the Chrome Web Store update URL.
 * pinned non-zero restores toolbar pin state; pinned_index >= 0 controls
 * relative ordering among imported pinned extensions (-1 appends). */
typedef struct ri_import_extension_entry {
	uint32_t struct_size;
	const char *extension_id;
	const char *update_url;
	int32_t pinned;
	int32_t pinned_index;
} ri_import_extension_entry;

/* Single decrypted credential to import into the profile's PasswordStore.
 * Timestamps are Unix epoch microseconds (UTC); 0 defaults to current time.
 * If signon_realm is NULL or empty, it is derived from origin_url's origin. */
typedef struct ri_import_password_entry {
	uint32_t struct_size;
	const char *origin_url;
	const char *signon_realm;
	const char *action_url;
	const char *username_element;
	const char *username;
	const char *password_element;
	const char *password;
	const char *note;
	int64_t date_created_us;
	int64_t date_last_used_us;
	int32_t blocked_by_user;
} ri_import_password_entry;

/* Cookie SameSite attribute for profile_import_cookies. */
typedef enum ri_cookie_same_site {
	RI_COOKIE_SAME_SITE_UNSPECIFIED = 0,
	RI_COOKIE_SAME_SITE_NO_RESTRICTION = 1,
	RI_COOKIE_SAME_SITE_LAX = 2,
	RI_COOKIE_SAME_SITE_STRICT = 3
} ri_cookie_same_site;

/* Single normalized cookie to inject into a profile's Network Service CookieManager.
 * Timestamps are Unix epoch microseconds (UTC); expiry_time_us=0 creates a session cookie.
 * partition_top_level_site may be NULL or empty for unpartitioned cookies. */
typedef struct ri_import_cookie_entry {
	uint32_t struct_size;
	const char *url;
	const char *name;
	const char *value;
	const char *domain;
	const char *path;
	int64_t creation_time_us;
	int64_t expiry_time_us;
	int64_t last_access_time_us;
	int32_t secure;
	int32_t http_only;
	ri_cookie_same_site same_site;
	const char *partition_top_level_site;
	int32_t partition_has_cross_site_ancestor;
} ri_import_cookie_entry;

/* Single search engine entry to import into Chromium's TemplateURLService.
 * keyword and search_url are required (search_url typically contains "{searchTerms}").
 * set_as_default non-zero requests making this engine the user's default search provider. */
typedef struct ri_import_search_engine_entry {
	uint32_t struct_size;
	const char *short_name;
	const char *keyword;
	const char *search_url;
	const char *suggest_url;
	const char *favicon_url;
	int32_t set_as_default;
} ri_import_search_engine_entry;

/* Single autofill address profile to import into Chromium's AddressDataManager. */
typedef struct ri_import_autofill_address {
	uint32_t struct_size;
	const char *full_name;
	const char *company_name;
	const char *street_address;
	const char *city;
	const char *state;
	const char *postal_code;
	const char *country_code;
	const char *phone_number;
	const char *email_address;
} ri_import_autofill_address;

/* Single local payment card to import into Chromium's PaymentsDataManager. */
typedef struct ri_import_autofill_card {
	uint32_t struct_size;
	const char *name_on_card;
	const char *card_number;
	int32_t expiration_month;
	int32_t expiration_year;
	const char *nickname;
} ri_import_autofill_card;

typedef struct ri_api_v2 {
	uint32_t struct_size;
	uint32_t api_version;

	/* Runtime and events */
	ri_status (*get_info)(ri_sdk_info *info);
	ri_status (*set_event_callback)(ri_event_callback callback, void *context);

	/* Profile management */
	ri_status (*profile_open)(const char *profile_key, ri_handle *profile);
	ri_status (*profile_close)(ri_handle profile);

	/* Tab lifecycle and view hierarchy */
	ri_status (*tab_create)(ri_handle profile, const char *url, ri_handle *tab);
	ri_status (*tab_close)(ri_handle tab);
	ri_status (*tab_attach)(ri_handle tab, void *parent_view);
	ri_status (*tab_detach)(ri_handle tab);
	ri_status (*tab_set_visible)(ri_handle tab, int visible);
	ri_status (*tab_focus)(ri_handle tab);
	ri_status (*tab_resign_focus)(ri_handle tab);

	/* Navigation controls */
	ri_status (*tab_navigate)(ri_handle tab, const char *url);
	ri_status (*tab_stop)(ri_handle tab);
	ri_status (*tab_reload)(ri_handle tab, int ignore_cache);
	ri_status (*tab_back)(ri_handle tab);
	ri_status (*tab_forward)(ri_handle tab);

	/* Audio and muting */
	ri_status (*tab_set_muted)(ri_handle tab, int muted);
	ri_status (*tab_is_muted)(ri_handle tab, int *muted);

	/* Navigation policy (Peek link routing) */
	ri_status (*tab_respond_navigation_policy)(uint64_t request_id,
											   ri_navigation_policy_decision decision);

	/* Find in page */
	ri_status (*tab_find)(ri_handle tab, const char *query, int forward, int match_case,
						  int find_next);
	ri_status (*tab_stop_find)(ri_handle tab, int clear_selection);

	/* Edit commands */
	ri_status (*tab_execute_edit_command)(ri_handle tab, const char *command);

	/* Permissions */
	ri_status (*tab_respond_permission)(uint64_t request_id, ri_permission_decision decision);

	/* Downloads */
	ri_status (*download_cancel)(uint64_t download_id);
	ri_status (*download_pause)(uint64_t download_id);
	ri_status (*download_resume)(uint64_t download_id);

	/* Page zoom */
	ri_status (*tab_set_zoom)(ri_handle tab, double factor);
	ri_status (*tab_get_zoom)(ri_handle tab, double *factor);

	/* DevTools */
	ri_status (*tab_show_devtools)(ri_handle tab, int detached);
	ri_status (*tab_close_devtools)(ri_handle tab);
	ri_status (*tab_inspect_element_at)(ri_handle tab, int x, int y);

	/* JavaScript evaluation */
	ri_status (*tab_evaluate_javascript)(ri_handle tab, uint64_t request_id, const char *script);

	/* Application */
	ri_status (*request_quit)(void);

	/* Profile-scoped omnibar */
	ri_status (*omnibar_open)(ri_handle profile, ri_omnibar_callback callback, void *context,
							  ri_handle *session);
	ri_status (*omnibar_close)(ri_handle session);
	/* cursor_utf8 is a byte offset at a Unicode scalar boundary. */
	ri_status (*omnibar_query)(ri_handle session, uint64_t request_id, const char *text,
							   size_t cursor_utf8, ri_handle active_tab);
	ri_status (*omnibar_cancel)(ri_handle session);
	/* target_tab=0 creates a tab; out_tab receives the navigated tab handle. */
	ri_status (*omnibar_accept)(ri_handle session, uint64_t generation, uint64_t candidate_id,
								ri_handle target_tab, ri_handle *out_tab);

	/* Profile-scoped favicon cache lookup. Queries read Chromium's on-disk
	 * favicon database and never initiate a network request. */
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

	/* Renderer hang monitor */
	ri_status (*tab_wait_for_renderer)(ri_handle tab);

	/* DevTools state query */
	ri_status (*tab_is_devtools_open)(ri_handle tab, int *is_open);

	/* Profile-scoped site permissions backed by Chromium HostContentSettingsMap */
	ri_status (*profile_get_site_permission)(ri_handle profile, const char *origin,
											 ri_permission_type type,
											 ri_site_permission_setting *out_setting);
	ri_status (*profile_set_site_permission)(ri_handle profile, const char *origin,
											 ri_permission_type type,
											 ri_site_permission_setting setting);

	/* Profile-scoped browsing data and history management */
	ri_status (*profile_clear_site_data)(ri_handle profile, const char *origin);
	ri_status (*profile_delete_history_url)(ri_handle profile, const char *url);
	ri_status (*profile_clear_history)(ri_handle profile);

	/* Public Suffix List domain comparison backed by Chromium net::registry_controlled_domains */
	ri_status (*url_same_registrable_domain)(const char *url_a, const char *url_b, int *same_site);

	/* Profile-scoped async paginated history queries backed by Chromium HistoryService.
	 * Pass end_time_us=0 for the first page (most recent visits); pass the prior
	 * page's next_end_time_us to load older pages. query may be NULL or "" for
	 * unfiltered browsing history. max_count=0 defaults to 100 entries per page. */
	ri_status (*history_open)(ri_handle profile, ri_history_callback callback, void *context,
							  ri_handle *session);
	ri_status (*history_close)(ri_handle session);
	ri_status (*history_query)(ri_handle session, uint64_t request_id, const char *query,
							   int64_t end_time_us, uint32_t max_count);
	ri_status (*history_cancel)(ri_handle session);

	/* Granular profile-scoped site clearing (appended for ABI compatibility). */
	ri_status (*profile_clear_site_cache)(ri_handle profile, const char *origin);
	ri_status (*profile_clear_site_cookies)(ri_handle profile, const char *origin);

	/* Targeted DevTools panel reveal/toggle and interactive inspect mode. */
	ri_status (*tab_devtools_action)(ri_handle tab, ri_devtools_action action);

	/* Permission-free async page capture (viewport/portion, full page, portrait). */
	ri_status (*tab_capture_page)(ri_handle tab, uint64_t request_id,
								  const ri_capture_options *options, ri_capture_callback callback,
								  void *context);

	/* Authoritative TLS security state and DER X.509 certificate chain
	 * (invokes callback synchronously on the UI thread). */
	ri_status (*tab_get_security_info)(ri_handle tab, ri_security_info_callback callback,
									   void *context);

	/* Authoritative NavigationController back/forward stack query (invokes
	 * callback synchronously) and absolute history index jump. */
	ri_status (*tab_get_navigation_stack)(ri_handle tab, ri_navigation_stack_callback callback,
										  void *context);
	ri_status (*tab_go_to_navigation_index)(ri_handle tab, int32_t index);

	/* Native DevTools hosting (appended for ABI compatibility). */
	ri_status (*tab_get_devtools_state)(ri_handle tab, ri_devtools_state *out_state);
	ri_status (*tab_attach_devtools)(ri_handle tab, void *parent_view);
	ri_status (*tab_set_devtools_visible)(ri_handle tab, int visible);
	ri_status (*tab_focus_devtools)(ri_handle tab);
	ri_status (*tab_devtools_set_dock_side)(ri_handle tab, ri_devtools_dock_side dock_side);
	ri_status (*tab_devtools_execute_edit_command)(ri_handle tab, const char *command);

	/* Async page capture cancellation (request_id=0 cancels any active capture). */
	ri_status (*tab_cancel_capture)(ri_handle tab, uint64_t request_id);

	/* Permanently remove a closed profile's on-disk data directory. */
	ri_status (*profile_delete_data)(const char *profile_key);

	/* Exit HTML5 tab fullscreen mode (no-op when tab is not fullscreen). */
	ri_status (*tab_exit_fullscreen)(ri_handle tab);

	/* Query the tab's current resolved page theme and main-frame background
	 * color. Caller must set out_color->struct_size = sizeof(*out_color). */
	ri_status (*tab_get_theme_color)(ri_handle tab, ri_theme_color *out_color);

	/* Register or clear the macOS Dock menu provider callback (appended for ABI
	 * compatibility). Passing NULL clears the custom provider so AppKit supplies
	 * its default Dock menu. */
	ri_status (*set_dock_menu_callback)(ri_dock_menu_callback callback, void *context);

	/* Headless browser window host registration and tab synchronization. The
	 * native client remains the authoritative owner of windows and tabs; these
	 * hooks mirror client window/tab state into Chromium's BrowserWindowInterface,
	 * TabListInterface, and extension WindowController registries with zero
	 * Chromium NSWindow or Views instances. */
	ri_status (*window_register)(ri_handle profile, void *native_window, ri_handle *out_window);
	ri_status (*window_unregister)(ri_handle window);
	ri_status (*window_set_active)(ri_handle window, int active);
	ri_status (*window_sync_tabs)(ri_handle window, const ri_handle *tabs, size_t tab_count,
								  ri_handle active_tab);

	/* Query whether the tab's currently focused DOM element is editable. */
	ri_status (*tab_is_focused_element_editable)(ri_handle tab, int *is_editable);

	/* Chrome MV3 Extensions runtime (appended for ABI compatibility). */
	ri_status (*profile_list_extensions)(ri_handle profile, ri_handle tab,
										 ri_extension_list_callback callback, void *context);
	ri_status (*profile_set_extension_pinned)(ri_handle profile, const char *extension_id,
											  int pinned);
	ri_status (*profile_move_pinned_extension)(ri_handle profile, const char *extension_id,
											   size_t target_index);
	ri_status (*profile_set_extension_enabled)(ri_handle profile, const char *extension_id,
											   int enabled);
	ri_status (*profile_uninstall_extension)(ri_handle profile, const char *extension_id,
											 int show_prompt);
	ri_status (*profile_install_unpacked_extension)(ri_handle profile, const char *directory_path);
	ri_status (*profile_install_crx_extension)(ri_handle profile, const char *crx_path);

	/* Invoke an extension action on tab. Sets *out_popup to the opaque popup
	 * handle when a popup opens, or 0 when onClicked/blocked actions ran
	 * directly without opening a popup. */
	ri_status (*tab_invoke_extension_action)(ri_handle tab, const char *extension_id,
											 ri_handle *out_popup);

	/* Headless extension popup view hosting and lifecycle controls. */
	ri_status (*extension_popup_attach)(ri_handle popup, void *parent_view);
	ri_status (*extension_popup_detach)(ri_handle popup);
	ri_status (*extension_popup_focus)(ri_handle popup);
	ri_status (*extension_popup_close)(ri_handle popup);
	ri_status (*extension_popup_inspect)(ri_handle popup);

	/* Extension action right-click context menu (query/execute/dismiss). */
	ri_status (*tab_query_extension_action_menu)(ri_handle tab, const char *extension_id,
												 ri_extension_action_menu_callback callback,
												 void *context);
	ri_status (*extension_action_menu_execute)(uint64_t request_id, int32_t command_id);
	ri_status (*extension_action_menu_dismiss)(uint64_t request_id);

	/* Respond to a pending RI_EXTENSION_PROMPT_REQUESTED prompt. */
	ri_status (*extension_respond_prompt)(uint64_t request_id,
										  ri_extension_prompt_decision decision);

	/* Per-profile chrome.commands enumeration and keybinding dispatch. */
	ri_status (*profile_list_extension_commands)(ri_handle profile,
												 ri_extension_command_list_callback callback,
												 void *context);
	ri_status (*profile_dispatch_extension_command)(ri_handle profile, ri_handle window,
													const char *extension_id,
													const char *command_name);
	ri_status (*profile_dispatch_extension_accelerator)(ri_handle profile, ri_handle window,
														int32_t key_code, uint32_t modifiers,
														int *out_handled);

	/* Profile-scoped async batch browser import primitives (appended for ABI compatibility). */
	ri_status (*profile_import_history)(ri_handle profile, uint64_t request_id,
										const ri_import_history_entry *entries, size_t count,
										ri_import_callback callback, void *context);
	ri_status (*profile_import_favicons)(ri_handle profile, uint64_t request_id,
										 const ri_import_favicon_entry *entries, size_t count,
										 ri_import_callback callback, void *context);
	ri_status (*profile_import_extensions)(ri_handle profile, uint64_t request_id,
										   const ri_import_extension_entry *entries, size_t count,
										   ri_import_callback callback, void *context);
	ri_status (*profile_import_passwords)(ri_handle profile, uint64_t request_id,
										  const ri_import_password_entry *entries, size_t count,
										  ri_import_callback callback, void *context);
	ri_status (*profile_import_cookies)(ri_handle profile, uint64_t request_id,
										const ri_import_cookie_entry *entries, size_t count,
										ri_import_callback callback, void *context);
	ri_status (*profile_import_search_engines)(ri_handle profile, uint64_t request_id,
											   const ri_import_search_engine_entry *entries,
											   size_t count, ri_import_callback callback,
											   void *context);
	ri_status (*profile_import_autofill)(ri_handle profile, uint64_t request_id,
										 const ri_import_autofill_address *addresses,
										 size_t address_count, const ri_import_autofill_card *cards,
										 size_t card_count, ri_import_callback callback,
										 void *context);

	/* HTTP Basic / Digest / Proxy authentication response (appended for ABI compatibility). */
	ri_status (*tab_respond_auth)(uint64_t request_id, int32_t accept, const char *username,
								  const char *password);

	/* JavaScript dialogs and beforeunload handling (appended for ABI compatibility). */
	ri_status (*tab_respond_js_dialog)(uint64_t request_id, int32_t accept,
									   const char *prompt_text);
	ri_status (*tab_need_beforeunload)(ri_handle tab, int32_t *out_needed);
	ri_status (*tab_dispatch_beforeunload)(ri_handle tab, int32_t auto_cancel);

	/* HTML5 color chooser response (appended for ABI compatibility). */
	ri_status (*tab_respond_color_chooser)(uint64_t request_id, int32_t accept, uint8_t r,
										   uint8_t g, uint8_t b, uint8_t a);

	/* HTML5 Picture-in-Picture query and exit (appended for ABI compatibility). */
	ri_status (*tab_is_picture_in_picture)(ri_handle tab, int32_t *out_is_pip);
	ri_status (*tab_exit_picture_in_picture)(ri_handle tab);

	/* Save Web Page to disk (appended for ABI compatibility). */
	ri_status (*tab_save_page)(ri_handle tab, const char *main_file_path, const char *resources_dir,
							   ri_save_page_type save_type);

	/* Profile-scoped download directory and prompt preferences (appended for ABI compatibility).
	 * In profile_get_download_prefs, dir_buffer may be NULL with dir_buffer_size=0 to query the
	 * required byte length (excluding null terminator) in out_dir_len.
	 * In profile_set_download_prefs, pass download_dir=NULL to leave the directory unchanged,
	 * download_dir="" to reset to Chromium's default download directory, and
	 * prompt_for_download < 0 to leave the prompt flag unchanged. */
	ri_status (*profile_get_download_prefs)(ri_handle profile, char *dir_buffer,
											size_t dir_buffer_size, size_t *out_dir_len,
											int32_t *out_prompt_for_download);
	ri_status (*profile_set_download_prefs)(ri_handle profile, const char *download_dir,
											int32_t prompt_for_download);

	/* Password save/update prompt response (appended for ABI compatibility).
	 * Pass edited_username=NULL to keep the original pending username. */
	ri_status (*tab_respond_password_prompt)(uint64_t request_id,
											 ri_password_prompt_decision decision,
											 const char *edited_username);

	/* Autofill address/payment card prompt response (appended for ABI compatibility). */
	ri_status (*tab_respond_autofill_prompt)(uint64_t request_id,
											 ri_autofill_prompt_decision decision);
} ri_api_v2;

/* Engine entry points */
const void *ri_get_api_versioned(uint32_t requested_version);

/*
 * Forward engine startup.
 *
 * The client executable owns main() and calls ri_engine_run exactly once from
 * the main thread. The call blocks while the browser runs. on_engine_ready
 * fires once browser services are available and receives the versioned table;
 * the client creates its windows from that callback.
 */
typedef struct ri_engine_config {
	uint32_t struct_size;
	int argc;
	const char *const *argv;
	void (*on_engine_ready)(void *context, const ri_api_v2 *api);
	void (*on_engine_shutdown)(void *context);
	void *context;
} ri_engine_config;

ri_status ri_engine_run(const ri_engine_config *config);

/* Native client entry points (host-started contract) */
typedef int (*ri_client_start_v2_fn)(const ri_api_v2 *api);
typedef void (*ri_client_stop_fn)(void);

#ifdef __cplusplus
}
#endif

#endif /* RIARC_SDK_H */
