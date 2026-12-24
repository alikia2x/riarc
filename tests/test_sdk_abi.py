"""C ABI v2 compatibility, layout, and boundary contract tests for sdk/include/riarc.h."""

from __future__ import annotations

from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from source_boundary import chromium_include_violations


REPO_ROOT = Path(__file__).resolve().parents[1]
HEADER_PATH = REPO_ROOT / "sdk/include/riarc.h"
sys.path.insert(0, str(REPO_ROOT / "scripts"))
import macos_sdk


class SdkAbiContractTests(unittest.TestCase):
    def test_header_has_no_chromium_internal_includes(self):
        self.assertEqual(chromium_include_violations(HEADER_PATH.parent), [])

    def test_c11_and_cpp20_abi_layout_and_backwards_compatibility(self):
        c_probe = r"""
#include <stddef.h>
#include <stdint.h>
#include "riarc.h"

_Static_assert(RI_API_VERSION_2 == 2u, "API version 2 must remain 2");

/* Capability bit positions for the v2 extensions */
_Static_assert(RI_CAP_DEVTOOLS_PANELS == (1u << 20), "RI_CAP_DEVTOOLS_PANELS bit");
_Static_assert(RI_CAP_PAGE_CAPTURE == (1u << 21), "RI_CAP_PAGE_CAPTURE bit");
_Static_assert(RI_CAP_SECURITY_INFO == (1u << 22), "RI_CAP_SECURITY_INFO bit");
_Static_assert(RI_CAP_NAVIGATION_STACK == (1u << 23), "RI_CAP_NAVIGATION_STACK bit");
_Static_assert(RI_CAP_DEVTOOLS_HOSTING == (1u << 24), "RI_CAP_DEVTOOLS_HOSTING bit");
_Static_assert(RI_CAP_PERMISSION_DISMISS == (1u << 25), "RI_CAP_PERMISSION_DISMISS bit");
_Static_assert(RI_CAP_THEME_COLOR == (1u << 26), "RI_CAP_THEME_COLOR bit");
_Static_assert(RI_CAP_OMNIBAR_METADATA == (1u << 27), "RI_CAP_OMNIBAR_METADATA bit");
_Static_assert(RI_CAP_CAPTURE_RESIZE == (1u << 28), "RI_CAP_CAPTURE_RESIZE bit");
_Static_assert(RI_CAP_DOCK_MENU == (1u << 29), "RI_CAP_DOCK_MENU bit");
_Static_assert(RI_CAP_WINDOW_HOST == (1u << 30), "RI_CAP_WINDOW_HOST bit");
_Static_assert(RI_CAP_NAVIGATION_LIFECYCLE == (UINT64_C(1) << 31),
               "RI_CAP_NAVIGATION_LIFECYCLE bit");
_Static_assert(RI_CAP_EDITABLE_STATE == (UINT64_C(1) << 32),
               "RI_CAP_EDITABLE_STATE bit");
_Static_assert(RI_CAP_EXTENSIONS == (UINT64_C(1) << 33),
               "RI_CAP_EXTENSIONS bit");
_Static_assert(RI_CAP_EXTENSION_COMMANDS == (UINT64_C(1) << 34),
               "RI_CAP_EXTENSION_COMMANDS bit");
_Static_assert(RI_CAP_EXTENSION_OMNIBOX == (UINT64_C(1) << 35),
               "RI_CAP_EXTENSION_OMNIBOX bit");
_Static_assert(RI_CAP_UNLIMITED_HISTORY == (UINT64_C(1) << 36),
               "RI_CAP_UNLIMITED_HISTORY bit");
_Static_assert(RI_CAP_BROWSER_IMPORT == (UINT64_C(1) << 37),
               "RI_CAP_BROWSER_IMPORT bit");
_Static_assert(RI_CAP_HTTP_AUTH == (UINT64_C(1) << 38),
               "RI_CAP_HTTP_AUTH bit");
_Static_assert(RI_CAP_JS_DIALOGS == (UINT64_C(1) << 39),
               "RI_CAP_JS_DIALOGS bit");
_Static_assert(RI_CAP_COLOR_CHOOSER == (UINT64_C(1) << 40),
               "RI_CAP_COLOR_CHOOSER bit");
_Static_assert(RI_CAP_PICTURE_IN_PICTURE == (UINT64_C(1) << 41),
               "RI_CAP_PICTURE_IN_PICTURE bit");
_Static_assert(RI_CAP_SAVE_PAGE == (UINT64_C(1) << 42),
               "RI_CAP_SAVE_PAGE bit");
_Static_assert(RI_CAP_DOWNLOAD_PREFS == (UINT64_C(1) << 43),
               "RI_CAP_DOWNLOAD_PREFS bit");
_Static_assert(RI_CAP_PASSWORD_PROMPTS == (UINT64_C(1) << 44),
               "RI_CAP_PASSWORD_PROMPTS bit");
_Static_assert(RI_CAP_AUTOFILL_PROMPTS == (UINT64_C(1) << 45),
               "RI_CAP_AUTOFILL_PROMPTS bit");

/* Event enum stability */
_Static_assert(RI_DEVTOOLS_ACTIVATE_REQUESTED == RI_DEVTOOLS_STATE_CHANGED + 1,
               "RI_DEVTOOLS_ACTIVATE_REQUESTED enum");
_Static_assert(RI_FULLSCREEN_CHANGED == RI_DEVTOOLS_ACTIVATE_REQUESTED + 1,
               "RI_FULLSCREEN_CHANGED enum");
_Static_assert(RI_THEME_COLOR_CHANGED == RI_FULLSCREEN_CHANGED + 1,
               "RI_THEME_COLOR_CHANGED enum");
_Static_assert(RI_NAVIGATION_COMMITTED == RI_THEME_COLOR_CHANGED + 1,
               "RI_NAVIGATION_COMMITTED enum");
_Static_assert(RI_NAVIGATION_ABORTED == RI_NAVIGATION_COMMITTED + 1,
               "RI_NAVIGATION_ABORTED enum");
_Static_assert(RI_PERMISSION_CANCELLED == RI_NAVIGATION_ABORTED + 1,
               "RI_PERMISSION_CANCELLED enum");
_Static_assert(RI_SITE_DATA_CLEARED == RI_PERMISSION_CANCELLED + 1,
               "RI_SITE_DATA_CLEARED enum");
_Static_assert(RI_HISTORY_CLEARED == RI_SITE_DATA_CLEARED + 1,
               "RI_HISTORY_CLEARED enum");
_Static_assert(RI_EXTENSIONS_CHANGED == RI_HISTORY_CLEARED + 1,
               "RI_EXTENSIONS_CHANGED enum");
_Static_assert(RI_EXTENSION_POPUP_OPENED == RI_EXTENSIONS_CHANGED + 1,
               "RI_EXTENSION_POPUP_OPENED enum");
_Static_assert(RI_EXTENSION_POPUP_RESIZED == RI_EXTENSION_POPUP_OPENED + 1,
               "RI_EXTENSION_POPUP_RESIZED enum");
_Static_assert(RI_EXTENSION_POPUP_CLOSED == RI_EXTENSION_POPUP_RESIZED + 1,
               "RI_EXTENSION_POPUP_CLOSED enum");
_Static_assert(RI_EXTENSION_PROMPT_REQUESTED == RI_EXTENSION_POPUP_CLOSED + 1,
               "RI_EXTENSION_PROMPT_REQUESTED enum");
_Static_assert(RI_EXTENSION_PROMPT_CANCELLED == RI_EXTENSION_PROMPT_REQUESTED + 1,
               "RI_EXTENSION_PROMPT_CANCELLED enum");
_Static_assert(RI_EXTENSION_INSTALL_COMPLETED == RI_EXTENSION_PROMPT_CANCELLED + 1,
               "RI_EXTENSION_INSTALL_COMPLETED enum");
_Static_assert(RI_EXTENSION_INSTALL_FAILED == RI_EXTENSION_INSTALL_COMPLETED + 1,
               "RI_EXTENSION_INSTALL_FAILED enum");
_Static_assert(RI_AUTH_REQUESTED == RI_EXTENSION_INSTALL_FAILED + 1,
               "RI_AUTH_REQUESTED enum");
_Static_assert(RI_AUTH_CANCELLED == RI_AUTH_REQUESTED + 1,
               "RI_AUTH_CANCELLED enum");
_Static_assert(RI_JS_DIALOG_REQUESTED == RI_AUTH_CANCELLED + 1,
               "RI_JS_DIALOG_REQUESTED enum");
_Static_assert(RI_JS_DIALOG_CANCELLED == RI_JS_DIALOG_REQUESTED + 1,
               "RI_JS_DIALOG_CANCELLED enum");
_Static_assert(RI_BEFOREUNLOAD_COMPLETED == RI_JS_DIALOG_CANCELLED + 1,
               "RI_BEFOREUNLOAD_COMPLETED enum");
_Static_assert(RI_COLOR_CHOOSER_REQUESTED == RI_BEFOREUNLOAD_COMPLETED + 1,
               "RI_COLOR_CHOOSER_REQUESTED enum");
_Static_assert(RI_COLOR_CHOOSER_CANCELLED == RI_COLOR_CHOOSER_REQUESTED + 1,
               "RI_COLOR_CHOOSER_CANCELLED enum");
_Static_assert(RI_PIP_STATE_CHANGED == RI_COLOR_CHOOSER_CANCELLED + 1,
               "RI_PIP_STATE_CHANGED enum");
_Static_assert(RI_PASSWORD_PROMPT_REQUESTED == RI_PIP_STATE_CHANGED + 1,
               "RI_PASSWORD_PROMPT_REQUESTED enum");
_Static_assert(RI_PASSWORD_PROMPT_CANCELLED == RI_PASSWORD_PROMPT_REQUESTED + 1,
               "RI_PASSWORD_PROMPT_CANCELLED enum");
_Static_assert(RI_AUTOFILL_PROMPT_REQUESTED == RI_PASSWORD_PROMPT_CANCELLED + 1,
               "RI_AUTOFILL_PROMPT_REQUESTED enum");
_Static_assert(RI_AUTOFILL_PROMPT_CANCELLED == RI_AUTOFILL_PROMPT_REQUESTED + 1,
               "RI_AUTOFILL_PROMPT_CANCELLED enum");

_Static_assert(RI_PERMISSION_CLIPBOARD_READ_WRITE == RI_PERMISSION_VIDEO_CAPTURE + 1,
               "RI_PERMISSION_CLIPBOARD_READ_WRITE enum");
_Static_assert(RI_PERMISSION_DISPLAY_CAPTURE == RI_PERMISSION_CLIPBOARD_READ_WRITE + 1,
               "RI_PERMISSION_DISPLAY_CAPTURE enum");
_Static_assert(RI_PERMISSION_AUTOMATIC_DOWNLOADS == RI_PERMISSION_DISPLAY_CAPTURE + 1,
               "RI_PERMISSION_AUTOMATIC_DOWNLOADS enum");
_Static_assert(RI_PERMISSION_STORAGE_ACCESS == RI_PERMISSION_SENSORS + 1,
               "RI_PERMISSION_STORAGE_ACCESS enum");

_Static_assert(RI_CONTEXT_ACTION_SAVE_IMAGE_AS == 23, "SAVE_IMAGE_AS enum");
_Static_assert(RI_CONTEXT_ACTION_COPY_IMAGE == 24, "COPY_IMAGE enum");
_Static_assert(RI_CONTEXT_ACTION_SAVE_LINK_AS == 25, "SAVE_LINK_AS enum");
_Static_assert(RI_CONTEXT_ACTION_SAVE_MEDIA_AS == 26, "SAVE_MEDIA_AS enum");
_Static_assert(RI_CONTEXT_ACTION_MEDIA_PLAY_PAUSE == 27, "MEDIA_PLAY_PAUSE enum");
_Static_assert(RI_CONTEXT_ACTION_MEDIA_MUTE == 28, "MEDIA_MUTE enum");
_Static_assert(RI_CONTEXT_ACTION_MEDIA_LOOP == 29, "MEDIA_LOOP enum");
_Static_assert(RI_CONTEXT_ACTION_MEDIA_CONTROLS == 30, "MEDIA_CONTROLS enum");
_Static_assert(RI_CONTEXT_ACTION_OPEN_MEDIA_NEW_TAB == 31, "OPEN_MEDIA_NEW_TAB enum");
_Static_assert(RI_CONTEXT_ACTION_MEDIA_TOGGLE_PIP == 32, "MEDIA_TOGGLE_PIP enum");
_Static_assert(RI_CONTEXT_ACTION_REPLACE_MISSPELLING == 33, "REPLACE_MISSPELLING enum");
_Static_assert(RI_CONTEXT_ACTION_ADD_TO_DICTIONARY == 34, "ADD_TO_DICTIONARY enum");
_Static_assert(RI_CONTEXT_ACTION_RELOAD_FRAME == 35, "RELOAD_FRAME enum");
_Static_assert(RI_CONTEXT_ACTION_VIEW_FRAME_SOURCE == 36, "VIEW_FRAME_SOURCE enum");
_Static_assert(RI_CONTEXT_ACTION_VIEW_PAGE_SOURCE == 37, "VIEW_PAGE_SOURCE enum");

_Static_assert(RI_CONTEXT_FLAG_CAN_SAVE_IMAGE == (1u << 12), "CAN_SAVE_IMAGE flag");
_Static_assert(RI_CONTEXT_FLAG_CAN_COPY_IMAGE == (1u << 13), "CAN_COPY_IMAGE flag");
_Static_assert(RI_CONTEXT_FLAG_CAN_SAVE_LINK == (1u << 14), "CAN_SAVE_LINK flag");
_Static_assert(RI_CONTEXT_FLAG_CAN_SAVE_MEDIA == (1u << 15), "CAN_SAVE_MEDIA flag");
_Static_assert(RI_CONTEXT_FLAG_IS_MEDIA == (1u << 16), "IS_MEDIA flag");
_Static_assert(RI_CONTEXT_FLAG_IS_SUBFRAME == (1u << 28), "IS_SUBFRAME flag");
_Static_assert(RI_CONTEXT_FLAG_CAN_VIEW_SOURCE == (1u << 29), "CAN_VIEW_SOURCE flag");
_Static_assert(RI_CONTEXT_FLAG_SPELLCHECK_ENABLED == (1u << 30), "SPELLCHECK_ENABLED flag");

_Static_assert(RI_JS_DIALOG_ALERT == 0, "JS_DIALOG_ALERT enum");
_Static_assert(RI_JS_DIALOG_CONFIRM == 1, "JS_DIALOG_CONFIRM enum");
_Static_assert(RI_JS_DIALOG_PROMPT == 2, "JS_DIALOG_PROMPT enum");
_Static_assert(RI_JS_DIALOG_BEFOREUNLOAD == 3, "JS_DIALOG_BEFOREUNLOAD enum");
_Static_assert(RI_SAVE_PAGE_HTML_ONLY == 0, "SAVE_PAGE_HTML_ONLY enum");
_Static_assert(RI_SAVE_PAGE_COMPLETE_HTML == 1, "SAVE_PAGE_COMPLETE_HTML enum");
_Static_assert(RI_SAVE_PAGE_MHTML == 2, "SAVE_PAGE_MHTML enum");
_Static_assert(RI_PASSWORD_PROMPT_SAVE == 0, "PASSWORD_PROMPT_SAVE enum");
_Static_assert(RI_PASSWORD_PROMPT_UPDATE == 1, "PASSWORD_PROMPT_UPDATE enum");
_Static_assert(RI_PASSWORD_PROMPT_DISMISS == 0, "PASSWORD_PROMPT_DISMISS enum");
_Static_assert(RI_PASSWORD_PROMPT_SAVE_OR_UPDATE == 1, "PASSWORD_PROMPT_SAVE_OR_UPDATE enum");
_Static_assert(RI_PASSWORD_PROMPT_NEVER == 2, "PASSWORD_PROMPT_NEVER enum");
_Static_assert(RI_AUTOFILL_PROMPT_SAVE_ADDRESS == 0, "AUTOFILL_PROMPT_SAVE_ADDRESS enum");
_Static_assert(RI_AUTOFILL_PROMPT_UPDATE_ADDRESS == 1, "AUTOFILL_PROMPT_UPDATE_ADDRESS enum");
_Static_assert(RI_AUTOFILL_PROMPT_SAVE_CARD == 2, "AUTOFILL_PROMPT_SAVE_CARD enum");
_Static_assert(RI_AUTOFILL_PROMPT_SAVE_CVC == 3, "AUTOFILL_PROMPT_SAVE_CVC enum");
_Static_assert(RI_AUTOFILL_PROMPT_DISMISS == 0, "AUTOFILL_PROMPT_DISMISS enum");
_Static_assert(RI_AUTOFILL_PROMPT_ACCEPT == 1, "AUTOFILL_PROMPT_ACCEPT enum");
_Static_assert(RI_AUTOFILL_PROMPT_DECLINE == 2, "AUTOFILL_PROMPT_DECLINE enum");

_Static_assert(RI_EXTENSION_SITE_ACCESS_NONE == 0, "SITE_ACCESS_NONE enum");
_Static_assert(RI_EXTENSION_SITE_ACCESS_ON_CLICK == 1, "SITE_ACCESS_ON_CLICK enum");
_Static_assert(RI_EXTENSION_SITE_ACCESS_ON_SITE == 2, "SITE_ACCESS_ON_SITE enum");
_Static_assert(RI_EXTENSION_SITE_ACCESS_ON_ALL_SITES == 3, "SITE_ACCESS_ON_ALL_SITES enum");
_Static_assert(RI_EXTENSION_PROMPT_INSTALL == 1, "PROMPT_INSTALL enum");
_Static_assert(RI_EXTENSION_PROMPT_UNINSTALL == 2, "PROMPT_UNINSTALL enum");
_Static_assert(RI_EXTENSION_PROMPT_BLOCKED == 3, "PROMPT_BLOCKED enum");
_Static_assert(RI_EXTENSION_PROMPT_FRICTION == 4, "PROMPT_FRICTION enum");
_Static_assert(RI_EXTENSION_PROMPT_REENABLE == 5, "PROMPT_REENABLE enum");
_Static_assert(RI_EXTENSION_PROMPT_PERMISSIONS == 6, "PROMPT_PERMISSIONS enum");
_Static_assert(RI_EXTENSION_PROMPT_RELOAD_PAGE == 7, "PROMPT_RELOAD_PAGE enum");
_Static_assert(RI_EXTENSION_PROMPT_CANCEL == 0, "PROMPT_CANCEL enum");
_Static_assert(RI_EXTENSION_PROMPT_ACCEPT == 1, "PROMPT_ACCEPT enum");
_Static_assert(RI_EXTENSION_PROMPT_ACCEPT_WITH_OPTION == 2, "PROMPT_ACCEPT_WITH_OPTION enum");

_Static_assert(RI_SITE_DATA_SCOPE_ALL == 0, "SITE_DATA_SCOPE_ALL enum");
_Static_assert(RI_SITE_DATA_SCOPE_CACHE == 1, "SITE_DATA_SCOPE_CACHE enum");
_Static_assert(RI_SITE_DATA_SCOPE_COOKIES == 2, "SITE_DATA_SCOPE_COOKIES enum");

/* Enum stability */
_Static_assert(RI_PERMISSION_DENY == 0, "PERMISSION_DENY enum");
_Static_assert(RI_PERMISSION_ALLOW_ONCE == 1, "PERMISSION_ALLOW_ONCE enum");
_Static_assert(RI_PERMISSION_ALLOW_PERSISTENT == 2, "PERMISSION_ALLOW_PERSISTENT enum");
_Static_assert(RI_PERMISSION_DISMISS == 3, "PERMISSION_DISMISS enum");

_Static_assert(RI_OMNIBAR_CATEGORY_OTHER == 0, "OMNIBAR_CATEGORY_OTHER enum");
_Static_assert(RI_OMNIBAR_CATEGORY_URL == 1, "OMNIBAR_CATEGORY_URL enum");
_Static_assert(RI_OMNIBAR_CATEGORY_HISTORY == 2, "OMNIBAR_CATEGORY_HISTORY enum");
_Static_assert(RI_OMNIBAR_CATEGORY_BOOKMARK == 3, "OMNIBAR_CATEGORY_BOOKMARK enum");
_Static_assert(RI_OMNIBAR_CATEGORY_SEARCH == 4, "OMNIBAR_CATEGORY_SEARCH enum");
_Static_assert(RI_DEVTOOLS_DOCK_UNDOCKED == 0, "DOCK_UNDOCKED enum");
_Static_assert(RI_DEVTOOLS_DOCK_RIGHT == 1, "DOCK_RIGHT enum");
_Static_assert(RI_DEVTOOLS_DOCK_BOTTOM == 2, "DOCK_BOTTOM enum");
_Static_assert(RI_DEVTOOLS_DOCK_LEFT == 3, "DOCK_LEFT enum");
_Static_assert(RI_DEVTOOLS_ACTION_TOGGLE == 0, "TOGGLE enum");
_Static_assert(RI_DEVTOOLS_ACTION_SHOW == 1, "SHOW enum");
_Static_assert(RI_DEVTOOLS_ACTION_SHOW_CONSOLE == 2, "SHOW_CONSOLE enum");
_Static_assert(RI_DEVTOOLS_ACTION_SHOW_NETWORK == 3, "SHOW_NETWORK enum");
_Static_assert(RI_DEVTOOLS_ACTION_SHOW_ELEMENTS == 4, "SHOW_ELEMENTS enum");
_Static_assert(RI_DEVTOOLS_ACTION_INSPECT == 5, "INSPECT enum");

_Static_assert(RI_CAPTURE_VIEWPORT == 0, "CAPTURE_VIEWPORT enum");
_Static_assert(RI_CAPTURE_FULL_PAGE == 1, "CAPTURE_FULL_PAGE enum");
_Static_assert(RI_CAPTURE_PORTRAIT == 2, "CAPTURE_PORTRAIT enum");

_Static_assert(RI_SECURITY_STATE_LOCAL == 0, "SECURITY_STATE_LOCAL enum");
_Static_assert(RI_SECURITY_STATE_SECURE == 1, "SECURITY_STATE_SECURE enum");
_Static_assert(RI_SECURITY_STATE_MIXED == 2, "SECURITY_STATE_MIXED enum");
_Static_assert(RI_SECURITY_STATE_INSECURE == 3, "SECURITY_STATE_INSECURE enum");
_Static_assert(RI_COOKIE_SAME_SITE_UNSPECIFIED == 0, "COOKIE_SAME_SITE_UNSPECIFIED enum");
_Static_assert(RI_COOKIE_SAME_SITE_NO_RESTRICTION == 1, "COOKIE_SAME_SITE_NO_RESTRICTION enum");
_Static_assert(RI_COOKIE_SAME_SITE_LAX == 2, "COOKIE_SAME_SITE_LAX enum");
_Static_assert(RI_COOKIE_SAME_SITE_STRICT == 3, "COOKIE_SAME_SITE_STRICT enum");
_Static_assert(RI_HISTORY_VISIT_DEFAULT == 0, "HISTORY_VISIT_DEFAULT enum");
_Static_assert(RI_HISTORY_VISIT_LINK == 1, "HISTORY_VISIT_LINK enum");
_Static_assert(RI_HISTORY_VISIT_TYPED == 2, "HISTORY_VISIT_TYPED enum");

/* Struct versioning headers */
_Static_assert(offsetof(ri_sdk_info, struct_size) == 0, "sdk_info struct_size first");
_Static_assert(offsetof(ri_sdk_info, api_version) > offsetof(ri_sdk_info, struct_size),
               "sdk_info api_version order");
_Static_assert(offsetof(ri_sdk_info, capabilities) > offsetof(ri_sdk_info, api_version),
               "sdk_info capabilities order");
_Static_assert(offsetof(ri_sdk_info, engine) > offsetof(ri_sdk_info, capabilities),
               "sdk_info engine order");
_Static_assert(offsetof(ri_sdk_info, engine_version) > offsetof(ri_sdk_info, engine),
               "sdk_info engine_version order");
_Static_assert(offsetof(ri_sdk_info, engine_revision) > offsetof(ri_sdk_info, engine_version),
               "sdk_info engine_revision order");
_Static_assert(offsetof(ri_api_v2, get_info) > offsetof(ri_api_v2, api_version),
               "api_v2 get_info order");
_Static_assert(offsetof(ri_api_v2, request_quit) > offsetof(ri_api_v2, tab_evaluate_javascript),
               "api_v2 request_quit order");
_Static_assert(offsetof(ri_devtools_state, struct_size) == 0, "devtools_state struct_size first");
_Static_assert(offsetof(ri_capture_options, struct_size) == 0, "capture_options struct_size first");
_Static_assert(offsetof(ri_capture_result, struct_size) == 0, "capture_result struct_size first");
_Static_assert(offsetof(ri_security_info, struct_size) == 0, "security_info struct_size first");
_Static_assert(offsetof(ri_navigation_stack, struct_size) == 0, "navigation_stack struct_size first");
_Static_assert(offsetof(ri_theme_color, struct_size) == 0, "theme_color struct_size first");
_Static_assert(offsetof(ri_navigation_data, struct_size) == 0, "navigation_data struct_size first");
_Static_assert(offsetof(ri_extension_popup_data, struct_size) == 0, "extension_popup_data struct_size first");
_Static_assert(offsetof(ri_extension_prompt_data, struct_size) == 0, "extension_prompt_data struct_size first");
_Static_assert(offsetof(ri_extension_info, struct_size) == 0, "extension_info struct_size first");
_Static_assert(offsetof(ri_extension_list, struct_size) == 0, "extension_list struct_size first");
_Static_assert(offsetof(ri_extension_action_menu, struct_size) == 0, "extension_action_menu struct_size first");
_Static_assert(offsetof(ri_extension_command, struct_size) == 0, "extension_command struct_size first");
_Static_assert(offsetof(ri_extension_command_list, struct_size) == 0, "extension_command_list struct_size first");
_Static_assert(offsetof(ri_import_result, struct_size) == 0, "import_result struct_size first");
_Static_assert(offsetof(ri_import_history_entry, struct_size) == 0, "import_history_entry struct_size first");
_Static_assert(offsetof(ri_import_history_entry, transition) > offsetof(ri_import_history_entry, hidden),
               "ri_import_history_entry.transition must be appended after hidden");
_Static_assert(offsetof(ri_import_favicon_entry, struct_size) == 0, "import_favicon_entry struct_size first");
_Static_assert(offsetof(ri_import_extension_entry, struct_size) == 0, "import_extension_entry struct_size first");
_Static_assert(offsetof(ri_import_password_entry, struct_size) == 0, "import_password_entry struct_size first");
_Static_assert(offsetof(ri_import_cookie_entry, struct_size) == 0, "import_cookie_entry struct_size first");
_Static_assert(offsetof(ri_import_search_engine_entry, struct_size) == 0, "import_search_engine_entry struct_size first");
_Static_assert(offsetof(ri_import_autofill_address, struct_size) == 0, "import_autofill_address struct_size first");
_Static_assert(offsetof(ri_import_autofill_card, struct_size) == 0, "import_autofill_card struct_size first");
_Static_assert(offsetof(ri_password_prompt_data, struct_size) == 0, "password_prompt_data struct_size first");
_Static_assert(offsetof(ri_password_prompt_data, password_length) > offsetof(ri_password_prompt_data, can_never_save),
               "ri_password_prompt_data.password_length must be appended after can_never_save");
_Static_assert(offsetof(ri_autofill_prompt_data, struct_size) == 0, "autofill_prompt_data struct_size first");
_Static_assert(offsetof(ri_event, password_prompt) > offsetof(ri_event, color_chooser),
               "ri_event.password_prompt must be appended after color_chooser");
_Static_assert(offsetof(ri_event, autofill_prompt) > offsetof(ri_event, password_prompt),
               "ri_event.autofill_prompt must be appended after password_prompt");
_Static_assert(offsetof(ri_event, devtools) > offsetof(ri_event, favicon_png_size),
               "ri_event.devtools must be appended after favicon_png_size");
_Static_assert(offsetof(ri_event, theme_color) > offsetof(ri_event, devtools),
               "ri_event.theme_color must be appended after devtools");
_Static_assert(offsetof(ri_event, navigation) > offsetof(ri_event, theme_color),
               "ri_event.navigation must be appended after theme_color");
_Static_assert(offsetof(ri_event, page_url) > offsetof(ri_event, navigation),
               "ri_event.page_url must be appended after navigation");
_Static_assert(offsetof(ri_event, extension_popup) > offsetof(ri_event, page_url),
               "ri_event.extension_popup must be appended after page_url");
_Static_assert(offsetof(ri_event, extension_prompt) > offsetof(ri_event, extension_popup),
               "ri_event.extension_prompt must be appended after extension_popup");
_Static_assert(offsetof(ri_omnibar_candidate, inline_autocompletion) > offsetof(ri_omnibar_candidate, is_search),
               "ri_omnibar_candidate.inline_autocompletion must be appended after is_search");
_Static_assert(offsetof(ri_omnibar_candidate, category) > offsetof(ri_omnibar_candidate, inline_autocompletion),
               "ri_omnibar_candidate.category must follow inline_autocompletion");
_Static_assert(offsetof(ri_omnibar_snapshot, struct_size) > offsetof(ri_omnibar_snapshot, done),
               "ri_omnibar_snapshot.struct_size must be appended after done");
_Static_assert(offsetof(ri_omnibar_snapshot, candidate_struct_size) > offsetof(ri_omnibar_snapshot, struct_size),
               "ri_omnibar_snapshot.candidate_struct_size must follow struct_size");
_Static_assert(offsetof(ri_capture_options, target_pixel_width) > offsetof(ri_capture_options, device_scale_factor),
               "ri_capture_options.target_pixel_width must be appended after device_scale_factor");
_Static_assert(offsetof(ri_capture_options, target_pixel_height) > offsetof(ri_capture_options, target_pixel_width),
               "ri_capture_options.target_pixel_height must follow target_pixel_width");
_Static_assert(offsetof(ri_capture_options, device_scale_factor) + sizeof(((ri_capture_options *)0)->device_scale_factor) < sizeof(ri_capture_options),
               "ri_capture_options legacy prefix size must be smaller than extended struct");

/* Strictly append-only ordering in ri_api_v2 for struct_size backwards compatibility */
_Static_assert(offsetof(ri_api_v2, tab_devtools_action) > offsetof(ri_api_v2, profile_clear_site_cookies),
               "tab_devtools_action must be appended after profile_clear_site_cookies");
_Static_assert(offsetof(ri_api_v2, tab_capture_page) > offsetof(ri_api_v2, tab_devtools_action),
               "tab_capture_page must follow tab_devtools_action");
_Static_assert(offsetof(ri_api_v2, tab_get_security_info) > offsetof(ri_api_v2, tab_capture_page),
               "tab_get_security_info must follow tab_capture_page");
_Static_assert(offsetof(ri_api_v2, tab_get_navigation_stack) > offsetof(ri_api_v2, tab_get_security_info),
               "tab_get_navigation_stack must follow tab_get_security_info");
_Static_assert(offsetof(ri_api_v2, tab_go_to_navigation_index) > offsetof(ri_api_v2, tab_get_navigation_stack),
               "tab_go_to_navigation_index must follow tab_get_navigation_stack");
_Static_assert(offsetof(ri_api_v2, tab_get_devtools_state) > offsetof(ri_api_v2, tab_go_to_navigation_index),
               "tab_get_devtools_state must follow tab_go_to_navigation_index");
_Static_assert(offsetof(ri_api_v2, tab_attach_devtools) > offsetof(ri_api_v2, tab_get_devtools_state),
               "tab_attach_devtools must follow tab_get_devtools_state");
_Static_assert(offsetof(ri_api_v2, tab_set_devtools_visible) > offsetof(ri_api_v2, tab_attach_devtools),
               "tab_set_devtools_visible must follow tab_attach_devtools");
_Static_assert(offsetof(ri_api_v2, tab_focus_devtools) > offsetof(ri_api_v2, tab_set_devtools_visible),
               "tab_focus_devtools must follow tab_set_devtools_visible");
_Static_assert(offsetof(ri_api_v2, tab_devtools_set_dock_side) > offsetof(ri_api_v2, tab_focus_devtools),
               "tab_devtools_set_dock_side must follow tab_focus_devtools");
_Static_assert(offsetof(ri_api_v2, tab_devtools_execute_edit_command) > offsetof(ri_api_v2, tab_devtools_set_dock_side),
               "tab_devtools_execute_edit_command must follow tab_devtools_set_dock_side");
_Static_assert(offsetof(ri_api_v2, tab_cancel_capture) > offsetof(ri_api_v2, tab_devtools_execute_edit_command),
               "tab_cancel_capture must follow tab_devtools_execute_edit_command");
_Static_assert(offsetof(ri_api_v2, profile_delete_data) > offsetof(ri_api_v2, tab_cancel_capture),
               "profile_delete_data must follow tab_cancel_capture");
_Static_assert(offsetof(ri_api_v2, tab_exit_fullscreen) > offsetof(ri_api_v2, profile_delete_data),
               "tab_exit_fullscreen must follow profile_delete_data");
_Static_assert(offsetof(ri_api_v2, tab_get_theme_color) > offsetof(ri_api_v2, tab_exit_fullscreen),
               "tab_get_theme_color must follow tab_exit_fullscreen");
_Static_assert(offsetof(ri_api_v2, set_dock_menu_callback) > offsetof(ri_api_v2, tab_get_theme_color),
               "set_dock_menu_callback must follow tab_get_theme_color");
_Static_assert(offsetof(ri_api_v2, window_register) > offsetof(ri_api_v2, set_dock_menu_callback),
               "window_register must follow set_dock_menu_callback");
_Static_assert(offsetof(ri_api_v2, window_unregister) > offsetof(ri_api_v2, window_register),
               "window_unregister must follow window_register");
_Static_assert(offsetof(ri_api_v2, window_set_active) > offsetof(ri_api_v2, window_unregister),
               "window_set_active must follow window_unregister");
_Static_assert(offsetof(ri_api_v2, window_sync_tabs) > offsetof(ri_api_v2, window_set_active),
               "window_sync_tabs must follow window_set_active");
_Static_assert(offsetof(ri_api_v2, tab_is_focused_element_editable) > offsetof(ri_api_v2, window_sync_tabs),
               "tab_is_focused_element_editable must follow window_sync_tabs");
_Static_assert(offsetof(ri_api_v2, profile_list_extensions) > offsetof(ri_api_v2, tab_is_focused_element_editable),
               "profile_list_extensions must follow tab_is_focused_element_editable");
_Static_assert(offsetof(ri_api_v2, profile_set_extension_pinned) > offsetof(ri_api_v2, profile_list_extensions),
               "profile_set_extension_pinned ordering");
_Static_assert(offsetof(ri_api_v2, profile_move_pinned_extension) > offsetof(ri_api_v2, profile_set_extension_pinned),
               "profile_move_pinned_extension ordering");
_Static_assert(offsetof(ri_api_v2, profile_set_extension_enabled) > offsetof(ri_api_v2, profile_move_pinned_extension),
               "profile_set_extension_enabled ordering");
_Static_assert(offsetof(ri_api_v2, profile_uninstall_extension) > offsetof(ri_api_v2, profile_set_extension_enabled),
               "profile_uninstall_extension ordering");
_Static_assert(offsetof(ri_api_v2, profile_install_unpacked_extension) > offsetof(ri_api_v2, profile_uninstall_extension),
               "profile_install_unpacked_extension ordering");
_Static_assert(offsetof(ri_api_v2, profile_install_crx_extension) > offsetof(ri_api_v2, profile_install_unpacked_extension),
               "profile_install_crx_extension ordering");
_Static_assert(offsetof(ri_api_v2, tab_invoke_extension_action) > offsetof(ri_api_v2, profile_install_crx_extension),
               "tab_invoke_extension_action ordering");
_Static_assert(offsetof(ri_api_v2, extension_popup_attach) > offsetof(ri_api_v2, tab_invoke_extension_action),
               "extension_popup_attach ordering");
_Static_assert(offsetof(ri_api_v2, extension_popup_detach) > offsetof(ri_api_v2, extension_popup_attach),
               "extension_popup_detach ordering");
_Static_assert(offsetof(ri_api_v2, extension_popup_focus) > offsetof(ri_api_v2, extension_popup_detach),
               "extension_popup_focus ordering");
_Static_assert(offsetof(ri_api_v2, extension_popup_close) > offsetof(ri_api_v2, extension_popup_focus),
               "extension_popup_close ordering");
_Static_assert(offsetof(ri_api_v2, extension_popup_inspect) > offsetof(ri_api_v2, extension_popup_close),
               "extension_popup_inspect ordering");
_Static_assert(offsetof(ri_api_v2, tab_query_extension_action_menu) > offsetof(ri_api_v2, extension_popup_inspect),
               "tab_query_extension_action_menu ordering");
_Static_assert(offsetof(ri_api_v2, extension_action_menu_execute) > offsetof(ri_api_v2, tab_query_extension_action_menu),
               "extension_action_menu_execute ordering");
_Static_assert(offsetof(ri_api_v2, extension_action_menu_dismiss) > offsetof(ri_api_v2, extension_action_menu_execute),
               "extension_action_menu_dismiss ordering");
_Static_assert(offsetof(ri_api_v2, extension_respond_prompt) > offsetof(ri_api_v2, extension_action_menu_dismiss),
               "extension_respond_prompt ordering");
_Static_assert(offsetof(ri_api_v2, profile_list_extension_commands) > offsetof(ri_api_v2, extension_respond_prompt),
               "profile_list_extension_commands ordering");
_Static_assert(offsetof(ri_api_v2, profile_dispatch_extension_command) > offsetof(ri_api_v2, profile_list_extension_commands),
               "profile_dispatch_extension_command ordering");
_Static_assert(offsetof(ri_api_v2, profile_dispatch_extension_accelerator) > offsetof(ri_api_v2, profile_dispatch_extension_command),
               "profile_dispatch_extension_accelerator ordering");
_Static_assert(offsetof(ri_api_v2, profile_import_history) > offsetof(ri_api_v2, profile_dispatch_extension_accelerator),
               "profile_import_history ordering");
_Static_assert(offsetof(ri_api_v2, profile_import_favicons) > offsetof(ri_api_v2, profile_import_history),
               "profile_import_favicons ordering");
_Static_assert(offsetof(ri_api_v2, profile_import_extensions) > offsetof(ri_api_v2, profile_import_favicons),
               "profile_import_extensions ordering");
_Static_assert(offsetof(ri_api_v2, profile_import_passwords) > offsetof(ri_api_v2, profile_import_extensions),
               "profile_import_passwords ordering");
_Static_assert(offsetof(ri_api_v2, profile_import_cookies) > offsetof(ri_api_v2, profile_import_passwords),
               "profile_import_cookies ordering");
_Static_assert(offsetof(ri_api_v2, profile_import_search_engines) > offsetof(ri_api_v2, profile_import_cookies),
               "profile_import_search_engines ordering");
_Static_assert(offsetof(ri_api_v2, profile_import_autofill) > offsetof(ri_api_v2, profile_import_search_engines),
               "profile_import_autofill ordering");
_Static_assert(offsetof(ri_api_v2, tab_respond_auth) > offsetof(ri_api_v2, profile_import_autofill),
               "tab_respond_auth ordering");
_Static_assert(offsetof(ri_api_v2, tab_respond_js_dialog) > offsetof(ri_api_v2, tab_respond_auth),
               "tab_respond_js_dialog ordering");
_Static_assert(offsetof(ri_api_v2, tab_need_beforeunload) > offsetof(ri_api_v2, tab_respond_js_dialog),
               "tab_need_beforeunload ordering");
_Static_assert(offsetof(ri_api_v2, tab_dispatch_beforeunload) > offsetof(ri_api_v2, tab_need_beforeunload),
               "tab_dispatch_beforeunload ordering");
_Static_assert(offsetof(ri_api_v2, tab_respond_color_chooser) > offsetof(ri_api_v2, tab_dispatch_beforeunload),
               "tab_respond_color_chooser ordering");
_Static_assert(offsetof(ri_api_v2, tab_is_picture_in_picture) > offsetof(ri_api_v2, tab_respond_color_chooser),
               "tab_is_picture_in_picture ordering");
_Static_assert(offsetof(ri_api_v2, tab_exit_picture_in_picture) > offsetof(ri_api_v2, tab_is_picture_in_picture),
               "tab_exit_picture_in_picture ordering");
_Static_assert(offsetof(ri_api_v2, tab_save_page) > offsetof(ri_api_v2, tab_exit_picture_in_picture),
               "tab_save_page ordering");
_Static_assert(offsetof(ri_api_v2, profile_get_download_prefs) > offsetof(ri_api_v2, tab_save_page),
               "profile_get_download_prefs ordering");
_Static_assert(offsetof(ri_api_v2, profile_set_download_prefs) > offsetof(ri_api_v2, profile_get_download_prefs),
               "profile_set_download_prefs ordering");
_Static_assert(offsetof(ri_api_v2, tab_respond_password_prompt) > offsetof(ri_api_v2, profile_set_download_prefs),
               "tab_respond_password_prompt ordering");
_Static_assert(offsetof(ri_api_v2, tab_respond_autofill_prompt) > offsetof(ri_api_v2, tab_respond_password_prompt),
               "tab_respond_autofill_prompt ordering");
_Static_assert(offsetof(ri_context_menu_data, struct_size) > offsetof(ri_context_menu_data, dynamic_item_count),
               "ri_context_menu_data struct_size ordering");
_Static_assert(offsetof(ri_context_menu_data, page_url) > offsetof(ri_context_menu_data, struct_size),
               "ri_context_menu_data page_url ordering");
_Static_assert(offsetof(ri_context_menu_data, frame_url) > offsetof(ri_context_menu_data, page_url),
               "ri_context_menu_data frame_url ordering");
_Static_assert(offsetof(ri_context_menu_data, misspelled_word) > offsetof(ri_context_menu_data, frame_url),
               "ri_context_menu_data misspelled_word ordering");
_Static_assert(offsetof(ri_context_menu_data, dictionary_suggestions) > offsetof(ri_context_menu_data, misspelled_word),
               "ri_context_menu_data dictionary_suggestions ordering");
_Static_assert(offsetof(ri_context_menu_data, dictionary_suggestion_count) > offsetof(ri_context_menu_data, dictionary_suggestions),
               "ri_context_menu_data dictionary_suggestion_count ordering");

/* Verify function pointer signatures match public typedefs */
static ri_status stub_devtools(ri_handle t, ri_devtools_action a) { (void)t; (void)a; return RI_OK; }
static ri_status stub_capture(ri_handle t, uint64_t r, const ri_capture_options *o,
                              ri_capture_callback cb, void *ctx) {
	(void)t; (void)r; (void)o; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_security(ri_handle t, ri_security_info_callback cb, void *ctx) {
	(void)t; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_nav_stack(ri_handle t, ri_navigation_stack_callback cb, void *ctx) {
	(void)t; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_nav_jump(ri_handle t, int32_t idx) { (void)t; (void)idx; return RI_OK; }
static ri_status stub_dt_state(ri_handle t, ri_devtools_state *s) { (void)t; (void)s; return RI_OK; }
static ri_status stub_dt_attach(ri_handle t, void *v) { (void)t; (void)v; return RI_OK; }
static ri_status stub_dt_visible(ri_handle t, int v) { (void)t; (void)v; return RI_OK; }
static ri_status stub_dt_focus(ri_handle t) { (void)t; return RI_OK; }
static ri_status stub_dt_dock(ri_handle t, ri_devtools_dock_side s) { (void)t; (void)s; return RI_OK; }
static ri_status stub_dt_edit(ri_handle t, const char *c) { (void)t; (void)c; return RI_OK; }
static ri_status stub_cancel_capture(ri_handle t, uint64_t r) { (void)t; (void)r; return RI_OK; }
static ri_status stub_profile_delete(const char *k) { (void)k; return RI_OK; }
static ri_status stub_exit_fullscreen(ri_handle t) { (void)t; return RI_OK; }
static ri_status stub_get_theme_color(ri_handle t, ri_theme_color *c) { (void)t; (void)c; return RI_OK; }
static ri_status stub_set_dock_menu(ri_dock_menu_callback cb, void *ctx) {
	(void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_win_register(ri_handle p, void *nw, ri_handle *out) {
	(void)p; (void)nw; (void)out; return RI_OK;
}
static ri_status stub_win_unregister(ri_handle w) { (void)w; return RI_OK; }
static ri_status stub_win_set_active(ri_handle w, int a) { (void)w; (void)a; return RI_OK; }
static ri_status stub_win_sync_tabs(ri_handle w, const ri_handle *tabs, size_t n, ri_handle act) {
	(void)w; (void)tabs; (void)n; (void)act; return RI_OK;
}
static ri_status stub_editable(ri_handle t, int *out) { (void)t; (void)out; return RI_OK; }
static ri_status stub_ext_list(ri_handle p, ri_handle t, ri_extension_list_callback cb, void *ctx) {
	(void)p; (void)t; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_ext_pin(ri_handle p, const char *id, int pinned) {
	(void)p; (void)id; (void)pinned; return RI_OK;
}
static ri_status stub_ext_move_pin(ri_handle p, const char *id, size_t idx) {
	(void)p; (void)id; (void)idx; return RI_OK;
}
static ri_status stub_ext_enable(ri_handle p, const char *id, int en) {
	(void)p; (void)id; (void)en; return RI_OK;
}
static ri_status stub_ext_uninstall(ri_handle p, const char *id, int prompt) {
	(void)p; (void)id; (void)prompt; return RI_OK;
}
static ri_status stub_ext_install(ri_handle p, const char *path) {
	(void)p; (void)path; return RI_OK;
}
static ri_status stub_ext_invoke(ri_handle t, const char *id, ri_handle *out) {
	(void)t; (void)id; (void)out; return RI_OK;
}
static ri_status stub_popup_attach(ri_handle pop, void *v) { (void)pop; (void)v; return RI_OK; }
static ri_status stub_popup_op(ri_handle pop) { (void)pop; return RI_OK; }
static ri_status stub_ext_menu_query(ri_handle t, const char *id,
                                     ri_extension_action_menu_callback cb, void *ctx) {
	(void)t; (void)id; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_ext_menu_exec(uint64_t r, int32_t cmd) { (void)r; (void)cmd; return RI_OK; }
static ri_status stub_ext_menu_dismiss(uint64_t r) { (void)r; return RI_OK; }
static ri_status stub_ext_prompt(uint64_t r, ri_extension_prompt_decision d) {
	(void)r; (void)d; return RI_OK;
}
static ri_status stub_ext_cmds(ri_handle p, ri_extension_command_list_callback cb, void *ctx) {
	(void)p; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_ext_dispatch_cmd(ri_handle p, ri_handle w, const char *id, const char *cmd) {
	(void)p; (void)w; (void)id; (void)cmd; return RI_OK;
}
static ri_status stub_ext_dispatch_accel(ri_handle p, ri_handle w, int32_t k, uint32_t m, int *h) {
	(void)p; (void)w; (void)k; (void)m; (void)h; return RI_OK;
}
static ri_status stub_import_history(ri_handle p, uint64_t r, const ri_import_history_entry *e,
                                     size_t n, ri_import_callback cb, void *ctx) {
	(void)p; (void)r; (void)e; (void)n; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_import_favicons(ri_handle p, uint64_t r, const ri_import_favicon_entry *e,
                                      size_t n, ri_import_callback cb, void *ctx) {
	(void)p; (void)r; (void)e; (void)n; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_import_extensions(ri_handle p, uint64_t r, const ri_import_extension_entry *e,
                                        size_t n, ri_import_callback cb, void *ctx) {
	(void)p; (void)r; (void)e; (void)n; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_import_passwords(ri_handle p, uint64_t r, const ri_import_password_entry *e,
                                       size_t n, ri_import_callback cb, void *ctx) {
	(void)p; (void)r; (void)e; (void)n; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_import_cookies(ri_handle p, uint64_t r, const ri_import_cookie_entry *e,
                                     size_t n, ri_import_callback cb, void *ctx) {
	(void)p; (void)r; (void)e; (void)n; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_import_search_engines(ri_handle p, uint64_t r,
                                            const ri_import_search_engine_entry *e, size_t n,
                                            ri_import_callback cb, void *ctx) {
	(void)p; (void)r; (void)e; (void)n; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_import_autofill(ri_handle p, uint64_t r,
                                      const ri_import_autofill_address *a, size_t na,
                                      const ri_import_autofill_card *c, size_t nc,
                                      ri_import_callback cb, void *ctx) {
	(void)p; (void)r; (void)a; (void)na; (void)c; (void)nc; (void)cb; (void)ctx; return RI_OK;
}
static ri_status stub_respond_auth(uint64_t r, int32_t a, const char *u, const char *p) {
	(void)r; (void)a; (void)u; (void)p; return RI_OK;
}
static ri_status stub_respond_js_dialog(uint64_t r, int32_t a, const char *t) {
	(void)r; (void)a; (void)t; return RI_OK;
}
static ri_status stub_need_beforeunload(ri_handle t, int32_t *o) {
	(void)t; (void)o; return RI_OK;
}
static ri_status stub_dispatch_beforeunload(ri_handle t, int32_t c) {
	(void)t; (void)c; return RI_OK;
}
static ri_status stub_respond_color_chooser(uint64_t r, int32_t a, uint8_t cr, uint8_t cg,
                                            uint8_t cb, uint8_t ca) {
	(void)r; (void)a; (void)cr; (void)cg; (void)cb; (void)ca; return RI_OK;
}
static ri_status stub_respond_password_prompt(uint64_t r, ri_password_prompt_decision d,
                                              const char *u) {
	(void)r; (void)d; (void)u; return RI_OK;
}
static ri_status stub_respond_autofill_prompt(uint64_t r, ri_autofill_prompt_decision d) {
	(void)r; (void)d; return RI_OK;
}
static ri_status stub_is_pip(ri_handle t, int32_t *o) { (void)t; (void)o; return RI_OK; }
static ri_status stub_exit_pip(ri_handle t) { (void)t; return RI_OK; }
static ri_status stub_save_page(ri_handle t, const char *f, const char *d, ri_save_page_type s) {
	(void)t; (void)f; (void)d; (void)s; return RI_OK;
}
static ri_status stub_get_dl_prefs(ri_handle p, char *b, size_t bs, size_t *ol, int32_t *op) {
	(void)p; (void)b; (void)bs; (void)ol; (void)op; return RI_OK;
}
static ri_status stub_set_dl_prefs(ri_handle p, const char *d, int32_t pr) {
	(void)p; (void)d; (void)pr; return RI_OK;
}

int main(void) {
	ri_api_v2 api = {0};
	api.struct_size = sizeof(api);
	api.api_version = RI_API_VERSION_2;
	api.tab_devtools_action = stub_devtools;
	api.tab_capture_page = stub_capture;
	api.tab_get_security_info = stub_security;
	api.tab_get_navigation_stack = stub_nav_stack;
	api.tab_go_to_navigation_index = stub_nav_jump;
	api.tab_get_devtools_state = stub_dt_state;
	api.tab_attach_devtools = stub_dt_attach;
	api.tab_set_devtools_visible = stub_dt_visible;
	api.tab_focus_devtools = stub_dt_focus;
	api.tab_devtools_set_dock_side = stub_dt_dock;
	api.tab_devtools_execute_edit_command = stub_dt_edit;
	api.tab_cancel_capture = stub_cancel_capture;
	api.profile_delete_data = stub_profile_delete;
	api.tab_exit_fullscreen = stub_exit_fullscreen;
	api.tab_get_theme_color = stub_get_theme_color;
	api.set_dock_menu_callback = stub_set_dock_menu;
	api.window_register = stub_win_register;
	api.window_unregister = stub_win_unregister;
	api.window_set_active = stub_win_set_active;
	api.window_sync_tabs = stub_win_sync_tabs;
	api.tab_is_focused_element_editable = stub_editable;
	api.profile_list_extensions = stub_ext_list;
	api.profile_set_extension_pinned = stub_ext_pin;
	api.profile_move_pinned_extension = stub_ext_move_pin;
	api.profile_set_extension_enabled = stub_ext_enable;
	api.profile_uninstall_extension = stub_ext_uninstall;
	api.profile_install_unpacked_extension = stub_ext_install;
	api.profile_install_crx_extension = stub_ext_install;
	api.tab_invoke_extension_action = stub_ext_invoke;
	api.extension_popup_attach = stub_popup_attach;
	api.extension_popup_detach = stub_popup_op;
	api.extension_popup_focus = stub_popup_op;
	api.extension_popup_close = stub_popup_op;
	api.extension_popup_inspect = stub_popup_op;
	api.tab_query_extension_action_menu = stub_ext_menu_query;
	api.extension_action_menu_execute = stub_ext_menu_exec;
	api.extension_action_menu_dismiss = stub_ext_menu_dismiss;
	api.extension_respond_prompt = stub_ext_prompt;
	api.profile_list_extension_commands = stub_ext_cmds;
	api.profile_dispatch_extension_command = stub_ext_dispatch_cmd;
	api.profile_dispatch_extension_accelerator = stub_ext_dispatch_accel;
	api.profile_import_history = stub_import_history;
	api.profile_import_favicons = stub_import_favicons;
	api.profile_import_extensions = stub_import_extensions;
	api.profile_import_passwords = stub_import_passwords;
	api.profile_import_cookies = stub_import_cookies;
	api.profile_import_search_engines = stub_import_search_engines;
	api.profile_import_autofill = stub_import_autofill;
	api.tab_respond_auth = stub_respond_auth;
	api.tab_respond_js_dialog = stub_respond_js_dialog;
	api.tab_need_beforeunload = stub_need_beforeunload;
	api.tab_dispatch_beforeunload = stub_dispatch_beforeunload;
	api.tab_respond_color_chooser = stub_respond_color_chooser;
	api.tab_is_picture_in_picture = stub_is_pip;
	api.tab_exit_picture_in_picture = stub_exit_pip;
	api.tab_save_page = stub_save_page;
	api.profile_get_download_prefs = stub_get_dl_prefs;
	api.profile_set_download_prefs = stub_set_dl_prefs;
	api.tab_respond_password_prompt = stub_respond_password_prompt;
	api.tab_respond_autofill_prompt = stub_respond_autofill_prompt;
	ri_capture_options cap = {0};
	cap.struct_size = sizeof(cap);
	cap.mode = RI_CAPTURE_VIEWPORT;
	cap.target_pixel_width = 320;
	cap.target_pixel_height = 180;
	(void)api;
	(void)cap;
	return 0;
}
"""
        cpp_probe = r"""
#include <cstddef>
#include <cstdint>
#include "riarc.h"

static_assert(offsetof(ri_sdk_info, struct_size) == 0);
static_assert(offsetof(ri_sdk_info, api_version) > offsetof(ri_sdk_info, struct_size));
static_assert(offsetof(ri_sdk_info, capabilities) > offsetof(ri_sdk_info, api_version));
static_assert(offsetof(ri_sdk_info, engine) > offsetof(ri_sdk_info, capabilities));
static_assert(offsetof(ri_sdk_info, engine_version) > offsetof(ri_sdk_info, engine));
static_assert(offsetof(ri_sdk_info, engine_revision) > offsetof(ri_sdk_info, engine_version));
static_assert(offsetof(ri_api_v2, get_info) > offsetof(ri_api_v2, api_version));
static_assert(offsetof(ri_api_v2, request_quit) > offsetof(ri_api_v2, tab_evaluate_javascript));
static_assert(offsetof(ri_event, devtools) > offsetof(ri_event, favicon_png_size));
static_assert(offsetof(ri_event, theme_color) > offsetof(ri_event, devtools));
static_assert(offsetof(ri_event, navigation) > offsetof(ri_event, theme_color));
static_assert(offsetof(ri_event, page_url) > offsetof(ri_event, navigation));
static_assert(offsetof(ri_omnibar_candidate, inline_autocompletion) > offsetof(ri_omnibar_candidate, is_search));
static_assert(offsetof(ri_omnibar_candidate, category) > offsetof(ri_omnibar_candidate, inline_autocompletion));
static_assert(offsetof(ri_omnibar_snapshot, struct_size) > offsetof(ri_omnibar_snapshot, done));
static_assert(offsetof(ri_omnibar_snapshot, candidate_struct_size) > offsetof(ri_omnibar_snapshot, struct_size));
static_assert(offsetof(ri_capture_options, target_pixel_width) > offsetof(ri_capture_options, device_scale_factor));
static_assert(offsetof(ri_capture_options, target_pixel_height) > offsetof(ri_capture_options, target_pixel_width));
static_assert(offsetof(ri_api_v2, tab_devtools_action) > offsetof(ri_api_v2, profile_clear_site_cookies));
static_assert(offsetof(ri_api_v2, tab_capture_page) > offsetof(ri_api_v2, tab_devtools_action));
static_assert(offsetof(ri_api_v2, tab_get_security_info) > offsetof(ri_api_v2, tab_capture_page));
static_assert(offsetof(ri_api_v2, tab_get_navigation_stack) > offsetof(ri_api_v2, tab_get_security_info));
static_assert(offsetof(ri_api_v2, tab_go_to_navigation_index) > offsetof(ri_api_v2, tab_get_navigation_stack));
static_assert(offsetof(ri_api_v2, tab_get_devtools_state) > offsetof(ri_api_v2, tab_go_to_navigation_index));
static_assert(offsetof(ri_api_v2, tab_attach_devtools) > offsetof(ri_api_v2, tab_get_devtools_state));
static_assert(offsetof(ri_api_v2, tab_set_devtools_visible) > offsetof(ri_api_v2, tab_attach_devtools));
static_assert(offsetof(ri_api_v2, tab_focus_devtools) > offsetof(ri_api_v2, tab_set_devtools_visible));
static_assert(offsetof(ri_api_v2, tab_devtools_set_dock_side) > offsetof(ri_api_v2, tab_focus_devtools));
static_assert(offsetof(ri_api_v2, tab_devtools_execute_edit_command) > offsetof(ri_api_v2, tab_devtools_set_dock_side));
static_assert(offsetof(ri_api_v2, tab_cancel_capture) > offsetof(ri_api_v2, tab_devtools_execute_edit_command));
static_assert(offsetof(ri_api_v2, profile_delete_data) > offsetof(ri_api_v2, tab_cancel_capture));
static_assert(offsetof(ri_api_v2, tab_exit_fullscreen) > offsetof(ri_api_v2, profile_delete_data));
static_assert(offsetof(ri_api_v2, tab_get_theme_color) > offsetof(ri_api_v2, tab_exit_fullscreen));
static_assert(offsetof(ri_api_v2, set_dock_menu_callback) > offsetof(ri_api_v2, tab_get_theme_color));
static_assert(offsetof(ri_api_v2, window_register) > offsetof(ri_api_v2, set_dock_menu_callback));
static_assert(offsetof(ri_api_v2, window_unregister) > offsetof(ri_api_v2, window_register));
static_assert(offsetof(ri_api_v2, window_set_active) > offsetof(ri_api_v2, window_unregister));
static_assert(offsetof(ri_api_v2, window_sync_tabs) > offsetof(ri_api_v2, window_set_active));
static_assert(offsetof(ri_api_v2, tab_is_focused_element_editable) > offsetof(ri_api_v2, window_sync_tabs));
static_assert(offsetof(ri_api_v2, profile_list_extensions) > offsetof(ri_api_v2, tab_is_focused_element_editable));
static_assert(offsetof(ri_api_v2, profile_dispatch_extension_accelerator) > offsetof(ri_api_v2, profile_list_extensions));
static_assert(offsetof(ri_api_v2, profile_import_history) > offsetof(ri_api_v2, profile_dispatch_extension_accelerator));
static_assert(offsetof(ri_api_v2, profile_import_favicons) > offsetof(ri_api_v2, profile_import_history));
static_assert(offsetof(ri_api_v2, profile_import_extensions) > offsetof(ri_api_v2, profile_import_favicons));
static_assert(offsetof(ri_api_v2, profile_import_passwords) > offsetof(ri_api_v2, profile_import_extensions));
static_assert(offsetof(ri_api_v2, profile_import_cookies) > offsetof(ri_api_v2, profile_import_passwords));
static_assert(offsetof(ri_api_v2, profile_import_search_engines) > offsetof(ri_api_v2, profile_import_cookies));
static_assert(offsetof(ri_api_v2, profile_import_autofill) > offsetof(ri_api_v2, profile_import_search_engines));
static_assert(offsetof(ri_event, extension_popup) > offsetof(ri_event, page_url));
static_assert(offsetof(ri_event, extension_prompt) > offsetof(ri_event, extension_popup));
static_assert(offsetof(ri_event, auth_challenge) > offsetof(ri_event, extension_prompt));
static_assert(offsetof(ri_event, js_dialog) > offsetof(ri_event, auth_challenge));
static_assert(offsetof(ri_event, color_chooser) > offsetof(ri_event, js_dialog));
static_assert(offsetof(ri_event, password_prompt) > offsetof(ri_event, color_chooser));
static_assert(offsetof(ri_event, autofill_prompt) > offsetof(ri_event, password_prompt));
static_assert(offsetof(ri_api_v2, tab_respond_auth) > offsetof(ri_api_v2, profile_import_autofill));
static_assert(offsetof(ri_api_v2, profile_set_download_prefs) > offsetof(ri_api_v2, profile_get_download_prefs));
static_assert(offsetof(ri_api_v2, tab_respond_password_prompt) > offsetof(ri_api_v2, profile_set_download_prefs));
static_assert(offsetof(ri_api_v2, tab_respond_autofill_prompt) > offsetof(ri_api_v2, tab_respond_password_prompt));
static_assert(offsetof(ri_password_prompt_data, password_length) > offsetof(ri_password_prompt_data, can_never_save));
static_assert(offsetof(ri_context_menu_data, dictionary_suggestion_count) > offsetof(ri_context_menu_data, dictionary_suggestions));
static_assert(RI_CAP_DOCK_MENU == (1u << 29));
static_assert(RI_CAP_WINDOW_HOST == (1u << 30));
static_assert(RI_CAP_NAVIGATION_LIFECYCLE == (UINT64_C(1) << 31));
static_assert(RI_CAP_EDITABLE_STATE == (UINT64_C(1) << 32));
static_assert(RI_CAP_EXTENSIONS == (UINT64_C(1) << 33));
static_assert(RI_CAP_EXTENSION_COMMANDS == (UINT64_C(1) << 34));
static_assert(RI_CAP_EXTENSION_OMNIBOX == (UINT64_C(1) << 35));
static_assert(RI_CAP_UNLIMITED_HISTORY == (UINT64_C(1) << 36));
static_assert(RI_CAP_BROWSER_IMPORT == (UINT64_C(1) << 37));
static_assert(RI_CAP_HTTP_AUTH == (UINT64_C(1) << 38));
static_assert(RI_CAP_JS_DIALOGS == (UINT64_C(1) << 39));
static_assert(RI_CAP_COLOR_CHOOSER == (UINT64_C(1) << 40));
static_assert(RI_CAP_PICTURE_IN_PICTURE == (UINT64_C(1) << 41));
static_assert(RI_CAP_SAVE_PAGE == (UINT64_C(1) << 42));
static_assert(RI_CAP_DOWNLOAD_PREFS == (UINT64_C(1) << 43));
static_assert(RI_CAP_PASSWORD_PROMPTS == (UINT64_C(1) << 44));
static_assert(RI_CAP_AUTOFILL_PROMPTS == (UINT64_C(1) << 45));
static_assert(RI_EXTENSION_PROMPT_RELOAD_PAGE == 7);
static_assert(RI_COOKIE_SAME_SITE_STRICT == 3);

int main() {
	ri_api_v2 api{};
	api.struct_size = sizeof(api);
	(void)api;
	return 0;
}
"""
        with tempfile.TemporaryDirectory(prefix="riarc-abi-test-") as temp_dir:
            tmp = Path(temp_dir)
            c_src = tmp / "abi_probe.c"
            c_bin = tmp / "abi_probe_c"
            cpp_src = tmp / "abi_probe.cc"
            cpp_bin = tmp / "abi_probe_cpp"
            c_src.write_text(c_probe, encoding="utf-8")
            cpp_src.write_text(cpp_probe, encoding="utf-8")

            tool_env = macos_sdk.build_sdk_env(macos_sdk.resolve_macos_sdk())

            c_res = subprocess.run(
                ["xcrun", "clang", "-std=c11", "-Wall", "-Wextra", "-Werror",
                 f"-I{HEADER_PATH.parent}", str(c_src), "-o", str(c_bin)],
                capture_output=True, text=True, env=tool_env,
            )
            self.assertEqual(c_res.returncode, 0, msg=c_res.stderr)
            self.assertEqual(subprocess.run([str(c_bin)]).returncode, 0)

            cpp_res = subprocess.run(
                ["xcrun", "clang++", "-std=c++20", "-Wall", "-Wextra", "-Werror",
                 f"-I{HEADER_PATH.parent}", str(cpp_src), "-o", str(cpp_bin)],
                capture_output=True, text=True, env=tool_env,
            )
            self.assertEqual(cpp_res.returncode, 0, msg=cpp_res.stderr)
            self.assertEqual(subprocess.run([str(cpp_bin)]).returncode, 0)


if __name__ == "__main__":
    unittest.main()
