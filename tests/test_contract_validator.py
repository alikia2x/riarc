"""Synthetic validator cases, never a substitute for Chromium runtime tests."""

import copy
import base64
import json
import unittest

from run_sdk_contract import ContractFailure, verify_report
from contract_fixture import FAVICON_PNG


URL = "http://127.0.0.1:12345/start"


def event(kind, tab=0, profile=1, **fields):
    return {"type": kind, "tab": tab, "profile": profile, "code": 0, **fields}


def script(request, tab, value):
    return event("script_result", tab, 2 if tab == 4 else 1,
                 request_id=request, json=json.dumps(value))


def report(phase="write"):
    origin = URL.removesuffix("/start")
    personal = {"cookie": "riarc_sdk_profile=personal", "storage": "personal"}
    work = {"cookie": "riarc_sdk_profile=work", "storage": "work"}
    events = [
        event("profile_ready", profile=1), event("profile_ready", profile=2),
        event("native_attached", 3, is_nsview=True, is_hidden=False, frame={"width": 100, "height": 100}),
        event("navigation_finished", 3, url=URL),
        event("navigation_state_changed", 3, url=URL, code=4),
        event("navigation_state_changed", 3, url=URL, code=0),
        event("title_changed", 3, title="Riarc Contract Start"),
        event("navigation_finished", 3, url=origin + "/next"),
        event("navigation_state_changed", 3, url=origin + "/next", code=1),
        event("title_changed", 3, title="Riarc Contract Next"),
        event("navigation_finished", 3, url=URL),
        event("navigation_state_changed", 3, url=URL, code=2),
        event("navigation_finished", 3, url=origin + "/next"),
        event("navigation_state_changed", 3, url=origin + "/next", code=1),
        event("navigation_finished", 4, profile=2, url=URL),
        event("popup_created", 3, related_tab=5),
        event("navigation_finished", 5, url=origin + "/popup"),
        event("title_changed", 5, title="Riarc Fixture Popup"),
        script(1, 3, {"title": "Riarc Contract Next", "href": origin + "/next",
                      "readyState": "complete"}),
    ]
    if phase == "verify":
        events += [script(20, 3, personal), script(21, 4, work),
                   event("profile_persistence", primary_tab=3, secondary_tab=4, passed=True)]
    events += [
        script(10, 3, True),
        script(11, 4, work if phase == "verify" else {"cookie": "", "storage": None}),
        script(12, 4, True), script(13, 3, personal),
        event("profile_isolation", primary_tab=3, secondary_tab=4, passed=True),
        event("app_reopen_requested", profile=0),
        event("open_url_requested", profile=0, url=origin + "/host-request"),
        event("close_probe_submitted", 3, request_id=99),
        event("tab_closed", 3), event("closed_handle_rejected", 3, code=2),
        event("close_barrier_submitted", 5, request_id=100),
        script(100, 5, "complete"), event("close_probe_barrier", 5, closed_tab=3),
        event("tab_closed", 5), event("closed_handle_rejected", 5, code=2),
        event("tab_closed", 4, profile=2),
        event("closed_handle_rejected", 4, profile=2, code=2),
        event("profile_closed", profile=1), event("profile_closed", profile=2),
    ]
    return {"schema_version": 1, "storage_phase": phase,
            "lifecycle": {"client_stop_complete": True},
            "sdk": {"engine": "chromium", "engine_version": "155.0.8059.79",
                    "engine_revision": "original", "api_version": 2}, "events": events}


class ContractValidatorTests(unittest.TestCase):
    def verify(self, value):
        return verify_report(value, "original", URL, storage_phase=value["storage_phase"])

    def test_accepts_complete_write_and_restart_traces(self):
        for phase in ("write", "verify"):
            self.assertEqual(self.verify(report(phase))["api_version"], "2")

    def test_rejects_late_callback_without_client_diagnostic(self):
        value = report()
        value["events"].insert(-2, script(99, 3, "late"))
        with self.assertRaisesRegex(ContractFailure, "followed successful close"):
            self.verify(value)

    def test_navigation_commands_require_history_state_callbacks(self):
        value = report()
        value["events"] = [e for e in value["events"] if e["type"] != "navigation_state_changed"]
        with self.assertRaisesRegex(ContractFailure, "navigation state callbacks"):
            self.verify(value)

    def test_navigation_state_must_match_primary_tab_history(self):
        for mutation in ("wrong_tab", "always_disabled", "wrong_direction", "never_settled", "never_loading"):
            with self.subTest(mutation=mutation):
                value = report()
                for e in value["events"]:
                    if e["type"] != "navigation_state_changed":
                        continue
                    if mutation == "wrong_tab":
                        e["tab"] = 4
                    elif mutation == "always_disabled":
                        e["code"] &= 4
                    elif mutation == "wrong_direction":
                        e["code"] = (e["code"] & 4) | ((e["code"] & 1) << 1) | ((e["code"] & 2) >> 1)
                    elif mutation == "never_settled":
                        e["code"] |= 4
                    else:
                        e["code"] &= ~4
                with self.assertRaisesRegex(ContractFailure, "navigation state callbacks"):
                    self.verify(value)

    def test_rejects_late_navigation_state(self):
        value = report()
        value["events"].insert(-2, event("navigation_state_changed", 3, code=1))
        with self.assertRaisesRegex(ContractFailure, "followed successful close"):
            self.verify(value)

    def test_favicon_capability_requires_actual_png_delivery(self):
        value = report()
        value["sdk"]["capabilities"] = 1 << 6
        with self.assertRaisesRegex(ContractFailure, "without delivering"):
            self.verify(value)
        icon = event("favicon_changed", 3, favicon_png_size=len(FAVICON_PNG),
                     favicon_png_base64=base64.b64encode(FAVICON_PNG).decode())
        value["events"].insert(4, icon)
        self.assertTrue(self.verify(value)["favicon_verified"])
        icon["favicon_png_size"] += 1
        with self.assertRaisesRegex(ContractFailure, "byte count"):
            self.verify(value)

    def test_rejects_late_favicon_without_client_diagnostic(self):
        value = report()
        value["events"].insert(-2, event("favicon_changed", 3, favicon_png_size=0, favicon_png_base64=""))
        with self.assertRaisesRegex(ContractFailure, "followed successful close"):
            self.verify(value)

    def test_rejects_profile_teardown_that_masks_close_probe(self):
        value = report()
        closed = value["events"].pop(-2)
        value["events"].insert(0, closed)
        with self.assertRaisesRegex(ContractFailure, "teardown masked"):
            self.verify(value)

    def test_rejects_isolation_claim_with_shared_storage(self):
        value = report()
        probe = next(e for e in value["events"] if e.get("request_id") == 11)
        probe["json"] = json.dumps({"cookie": "riarc_sdk_profile=personal", "storage": "personal"})
        with self.assertRaisesRegex(ContractFailure, "raw JavaScript values"):
            self.verify(value)

    def test_rejects_persistence_checked_after_writes(self):
        value = report("verify")
        events = value["events"]
        probe = next(e for e in events if e.get("request_id") == 20)
        events.remove(probe)
        last_write = max(i for i, e in enumerate(events) if e.get("request_id") == 12)
        events.insert(last_write + 1, probe)
        with self.assertRaisesRegex(ContractFailure, "after storage was overwritten"):
            self.verify(value)

    def test_rejects_missing_host_entry_forwarding(self):
        value = report()
        value["events"] = [e for e in value["events"] if e["type"] != "open_url_requested"]
        with self.assertRaisesRegex(ContractFailure, "Dock reopen and external URL"):
            self.verify(value)

    def test_rejects_wrong_sdk_api(self):
        value = copy.deepcopy(report())
        value["sdk"]["api_version"] = 1
        with self.assertRaisesRegex(ContractFailure, "SDK API version 2"):
            self.verify(value)

    def test_rejects_attached_but_hidden_content(self):
        value = report()
        attachment = next(e for e in value["events"] if e["type"] == "native_attached")
        attachment["is_hidden"] = True
        with self.assertRaisesRegex(ContractFailure, "visible NSView"):
            self.verify(value)

    def test_v2_extended_capabilities_validate_all_four_surfaces(self):
        import struct
        import zlib

        def make_png(w: int, h: int) -> str:
            def chunk(kind: bytes, data: bytes) -> bytes:
                return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
            pixels = (b"\x00" + b"\xff\xff\xff\xff" * w) * h
            raw = (b"\x89PNG\r\n\x1a\n"
                   + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
                   + chunk(b"IDAT", zlib.compress(pixels))
                   + chunk(b"IEND", b""))
            return base64.b64encode(raw).decode(), len(raw)

        portion_b64, portion_sz = make_png(200, 150)
        resized_b64, resized_sz = make_png(320, 180)
        legacy_b64, legacy_sz = make_png(1000, 730)
        full_b64, full_sz = make_png(1000, 1800)
        portrait_b64, portrait_sz = make_png(390, 844)
        value = report()
        value["sdk"]["capabilities"] = (
            (1 << 20) | (1 << 21) | (1 << 22) | (1 << 23) | (1 << 24)
            | (1 << 25) | (1 << 26) | (1 << 27) | (1 << 28)
        )
        value["events"].insert(4, event("theme_color_changed", 3, theme_color={
            "has_color": True, "r": 0x12, "g": 0x34, "b": 0x56, "a": 0xFF,
            "has_theme_color": True, "theme_r": 0x12, "theme_g": 0x34, "theme_b": 0x56, "theme_a": 0xFF,
            "has_background_color": True, "background_r": 0xFF, "background_g": 0xFF, "background_b": 0xFF, "background_a": 0xFF,
        }))
        value["events"].insert(8, event("theme_color_changed", 3, theme_color={
            "has_color": True, "r": 0x20, "g": 0x24, "b": 0x28, "a": 0xFF,
            "has_theme_color": False, "theme_r": 0, "theme_g": 0, "theme_b": 0, "theme_a": 0,
            "has_background_color": True, "background_r": 0x20, "background_g": 0x24, "background_b": 0x28, "background_a": 0xFF,
        }))
        value["sdk"]["v2_extended_api"] = {
            "tab_devtools_action": True,
            "tab_capture_page": True,
            "tab_get_security_info": True,
            "tab_get_navigation_stack": True,
            "tab_go_to_navigation_index": True,
            "tab_get_devtools_state": True,
            "tab_attach_devtools": True,
            "tab_set_devtools_visible": True,
            "tab_focus_devtools": True,
            "tab_devtools_set_dock_side": True,
            "tab_devtools_execute_edit_command": True,
            "tab_cancel_capture": True,
            "profile_delete_data": True,
            "tab_exit_fullscreen": True,
            "tab_get_theme_color": True,
        }
        value["v2_extended_validation"] = {
            "devtools": {"invalid_action": 1, "invalid_handle": 2},
            "security_info": {
                "status": 0,
                "invalid_handle": 2,
                "info": {"state": 0, "has_cert_error": False, "has_mixed_content": False, "cert_count": 0},
            },
            "navigation_stack": {
                "before_status": 0,
                "invalid_handle": 2,
                "jump_negative": 1,
                "jump_out_of_bounds": 1,
                "jump_invalid_handle": 2,
                "jump_0_status": 0,
                "jump_1_status": 0,
                "after_jump_0_status": 0,
                "after_jump_1_status": 0,
                "before": {
                    "current_index": 1,
                    "entries": [
                        {"index": 0, "title": "Riarc Contract Start", "url": URL},
                        {"index": 1, "title": "Riarc Contract Next", "url": URL.removesuffix("/start") + "/next"},
                    ],
                },
                "after_jump_0": {"current_index": 0, "entries": []},
                "after_jump_1": {"current_index": 1, "entries": []},
            },
            "page_capture": {
                "invalid_mode": 1,
                "invalid_clip": 1,
                "invalid_portrait": 1,
                "invalid_handle": 2,
                "invalid_resize": 1,
                "invalid_resize_negative": 1,
                "invalid_resize_full_page": 1,
                "invalid_resize_portrait": 1,
                "portion_submit": 0,
                "resized_submit": 0,
                "legacy_struct_size_submit": 0,
                "full_page_submit": 0,
                "portrait_submit": 0,
                "close_probe_status": 0,
                "portion": {"status": 0, "png_size": portion_sz, "png_base64": portion_b64, "pixel_width": 200, "pixel_height": 150},
                "resized": {"status": 0, "png_size": resized_sz, "png_base64": resized_b64, "pixel_width": 320, "pixel_height": 180},
                "legacy": {"status": 0, "png_size": legacy_sz, "png_base64": legacy_b64, "pixel_width": 1000, "pixel_height": 730},
                "full_page": {"status": 0, "png_size": full_sz, "png_base64": full_b64, "pixel_width": 1000, "pixel_height": 1800},
                "portrait": {"status": 0, "png_size": portrait_sz, "png_base64": portrait_b64, "pixel_width": 390, "pixel_height": 844},
                "post_portrait_viewport": {"width": 1000, "height": 730},
            },
            "warm_view_pool": {
                "hide_status": 0,
                "redundant_hide_status": 0,
                "still_attached_when_hidden": True,
                "hidden_after_hide": True,
                "work_attach_status": 0,
                "work_hide_status": 0,
                "work_still_attached_when_hidden": True,
                "pool_count": 2,
                "reattach_status": 0,
                "idempotent_reattach_status": 0,
                "reattach_same_view": True,
                "reattach_frontmost": True,
                "reattach_visible": True,
                "removals_during_warm_switch": 0,
                "work_detach_status": 0,
                "removals_after_detach": 1,
                "pool_count_after_detach": 1,
            },
            "devtools_hosting": {
                "state_closed_status": 0,
                "state_closed": {"is_open": False, "is_docked": False, "dock_side": 0},
                "state_invalid_handle": 2,
                "attach_closed": 4,
                "attach_invalid_handle": 2,
                "visible_closed": 4,
                "focus_closed": 4,
                "edit_closed": 4,
                "dock_invalid_side": 1,
                "dock_invalid_handle": 2,
                "cancel_capture_invalid_handle": 2,
                "delete_profile_invalid_key": 1,
                "delete_profile_busy": 5,
                "exit_fullscreen_invalid_handle": 2,
                "exit_fullscreen_status": 0,
                "cancel_capture_submit": 0,
                "cancel_capture_status": 0,
                "cancelled_capture_fired": False,
                "disposable_close_status": 0,
                "delete_profile_status": 0,
                "notification_permission_type": 2,
                "notification_permission_respond_status": 0,
                "open_status": 0,
                "attach_status": 0,
                "attached_nsview": True,
                "state_open_status": 0,
                "state_open": {"is_open": True, "is_docked": True, "dock_side": 1},
                "visible_status": 0,
                "focus_status": 0,
                "edit_status": 0,
                "edit_invalid_status": 1,
                "dock_bottom_status": 0,
                "state_bottom": {"is_open": True, "is_docked": True, "dock_side": 2},
                "dock_undocked_status": 0,
                "state_undocked": {"is_open": True, "is_docked": False, "dock_side": 0},
                "detach_status": 0,
                "close_status": 0,
                "state_after_close_status": 0,
                "state_after_close": {"is_open": False, "is_docked": False, "dock_side": 0},
            },
            "permission_dismiss": {
                "invalid_handle": 2,
                "invalid_decision": 1,
                "dismiss_status": 0,
                "setting_after_dismiss_status": 0,
                "setting_after_dismiss": 0,
            },
            "theme_color": {
                "status": 0,
                "invalid_handle": 2,
                "invalid_arg": 1,
                "color": {
                    "has_color": True, "r": 0x20, "g": 0x24, "b": 0x28, "a": 0xFF,
                    "has_theme_color": False, "theme_r": 0, "theme_g": 0, "theme_b": 0, "theme_a": 0,
                    "has_background_color": True, "background_r": 0x20, "background_g": 0x24, "background_b": 0x28, "background_a": 0xFF,
                },
            },
            "omnibar_metadata": {
                "open_status": 0,
                "search_query_status": 0,
                "url_query_status": 0,
                "close_status": 0,
                "search_snapshot": {
                    "done": True,
                    "has_metadata": True,
                    "struct_size": 56,
                    "candidate_struct_size": 64,
                    "candidates": [
                        {
                            "candidate_id": 1,
                            "url": "https://www.google.com/search?q=riarc+smoke+query",
                            "contents": "riarc smoke query",
                            "description": "Google Search",
                            "fill_into_edit": "riarc smoke query",
                            "is_default": True,
                            "is_search": True,
                            "inline_autocompletion": "",
                            "category": 4,
                        }
                    ],
                },
                "url_snapshot": {
                    "done": True,
                    "has_metadata": True,
                    "struct_size": 56,
                    "candidate_struct_size": 64,
                    "candidates": [
                        {
                            "candidate_id": 1,
                            "url": URL,
                            "contents": URL,
                            "description": "Riarc Contract Start",
                            "fill_into_edit": URL,
                            "is_default": True,
                            "is_search": False,
                            "inline_autocompletion": "art",
                            "category": 2,
                        }
                    ],
                },
            },
        }
        summary = self.verify(value)
        self.assertTrue(summary["devtools_panels_verified"])
        self.assertTrue(summary["devtools_hosting_verified"])
        self.assertTrue(summary["permission_dismiss_verified"])
        self.assertTrue(summary["theme_color_verified"])
        self.assertTrue(summary["omnibar_metadata_verified"])
        self.assertTrue(summary["page_capture_verified"])
        self.assertTrue(summary["capture_resize_verified"])
        self.assertTrue(summary["warm_view_pool_verified"])
        self.assertTrue(summary["nav_state_dedup_verified"])
        self.assertTrue(summary["security_info_verified"])
        self.assertTrue(summary["navigation_stack_verified"])

        # Permission dismiss leaving BLOCK instead of ASK must be rejected.
        bad_perm = copy.deepcopy(value)
        bad_perm["v2_extended_validation"]["permission_dismiss"]["setting_after_dismiss"] = 2
        with self.assertRaisesRegex(ContractFailure, "ASK state"):
            self.verify(bad_perm)

        # Missing /start theme-color event must be rejected.
        bad_theme = copy.deepcopy(value)
        bad_theme["events"] = [e for e in bad_theme["events"] if e["type"] != "theme_color_changed"]
        with self.assertRaisesRegex(ContractFailure, "RI_THEME_COLOR_CHANGED"):
            self.verify(bad_theme)

        # Omnibar candidate with invalid category must be rejected.
        bad_omni = copy.deepcopy(value)
        bad_omni["v2_extended_validation"]["omnibar_metadata"]["search_snapshot"]["candidates"][0]["category"] = 99
        with self.assertRaisesRegex(ContractFailure, "invalid candidate metadata"):
            self.verify(bad_omni)

        # Missing history inline_autocompletion must be rejected.
        bad_inline = copy.deepcopy(value)
        bad_inline["v2_extended_validation"]["omnibar_metadata"]["url_snapshot"]["candidates"][0]["inline_autocompletion"] = ""
        with self.assertRaisesRegex(ContractFailure, "inline_autocompletion"):
            self.verify(bad_inline)

        # Portrait capture failing to restore live layout must be rejected.
        bad = copy.deepcopy(value)
        bad["v2_extended_validation"]["page_capture"]["post_portrait_viewport"] = {"width": 390, "height": 844}
        with self.assertRaisesRegex(ContractFailure, "restore live landscape"):
            self.verify(bad)

        # Dimension mismatch against PNG IHDR must be rejected.
        bad_dim = copy.deepcopy(value)
        bad_dim["v2_extended_validation"]["page_capture"]["portion"]["pixel_width"] = 199
        with self.assertRaisesRegex(ContractFailure, "do not match PNG IHDR"):
            self.verify(bad_dim)

        # Resized capture returning wrong dimensions must be rejected.
        bad_resize = copy.deepcopy(value)
        wrong_b64, wrong_sz = make_png(640, 360)
        bad_resize["v2_extended_validation"]["page_capture"]["resized"] = {
            "status": 0, "png_size": wrong_sz, "png_base64": wrong_b64,
            "pixel_width": 640, "pixel_height": 360,
        }
        with self.assertRaisesRegex(ContractFailure, "320x180"):
            self.verify(bad_resize)

        # Non-viewport capture accepting target resize dimensions must be rejected.
        for key in ("invalid_resize_full_page", "invalid_resize_portrait"):
            bad_non_vp_resize = copy.deepcopy(value)
            bad_non_vp_resize["v2_extended_validation"]["page_capture"][key] = 0
            with self.assertRaisesRegex(ContractFailure, "RI_CAP_CAPTURE_RESIZE"):
                self.verify(bad_non_vp_resize)

        # Warm view pool triggering removeFromSuperview during switch must be rejected.
        bad_pool = copy.deepcopy(value)
        bad_pool["v2_extended_validation"]["warm_view_pool"]["removals_during_warm_switch"] = 1
        with self.assertRaisesRegex(ContractFailure, "warm_view_pool"):
            self.verify(bad_pool)

        # Consecutive duplicate navigation_state_changed flags must be rejected.
        bad_dup_nav = copy.deepcopy(value)
        nav_idx = next(
            i for i, e in enumerate(bad_dup_nav["events"])
            if e["type"] == "navigation_state_changed" and e["code"] == 1
        )
        bad_dup_nav["events"].insert(nav_idx + 1, event("navigation_state_changed", 3, url=URL.removesuffix("/start") + "/next", code=1))
        with self.assertRaisesRegex(ContractFailure, "consecutive duplicate flags"):
            self.verify(bad_dup_nav)

    def test_wave1a_capabilities_validate_dock_host_webui_and_lifecycle(self):
        value = report("write")
        value["sdk"]["capabilities"] = (
            (1 << 29) | (1 << 30) | (1 << 31) | (1 << 32)
        )
        value["sdk"]["v2_extended_api"] = {
            "set_dock_menu_callback": True,
            "window_register": True,
            "window_unregister": True,
            "window_set_active": True,
            "window_sync_tabs": True,
            "tab_is_focused_element_editable": True,
        }
        value["events"].insert(4, event("navigation_committed", 3, url=URL, navigation={
            "document_epoch": 1,
            "is_same_document": False,
            "is_error_page": False,
            "net_error_code": 0,
        }))
        value["events"].insert(5, event(
            "favicon_changed", 3, url=URL.removesuffix("/start") + "/favicon.ico",
            page_url=URL,
            favicon_png_size=len(FAVICON_PNG),
            favicon_png_base64=base64.b64encode(FAVICON_PNG).decode(),
        ))
        value["v2_extended_validation"] = {
            "dock_menu": {
                "set_status": 0,
                "clear_status": 0,
                "has_client_item": True,
                "has_chrome_profile_menu": False,
                "cleared_returns_nil": True,
            },
            "window_host": {
                "invalid_profile": 2,
                "invalid_active": 2,
                "invalid_sync": 2,
                "invalid_unregister": 2,
                "register_status": 0,
                "set_active_status": 0,
                "sync_status": 0,
                "unregister_status": 0,
            },
            "wave1a_lifecycle": {
                "clear_cache_status": 0,
                "site_data_cleared_code": 0,
                "site_data_cleared_scope": 1,
                "delete_history_status": 0,
                "history_cleared_code": 0,
                "history_cleared_all": 0,
                "settings_committed": True,
                "settings_error_page": False,
                "settings_finished_code": 0,
                "settings_url": "chrome://settings/",
                "extensions_committed": True,
                "extensions_error_page": False,
                "extensions_finished_code": 0,
                "extensions_url": "chrome://extensions/",
                "unexpected_nswindow_count": 0,
                "unexpected_nswindow_classes": [],
                "same_document_committed": True,
                "same_document_epoch_unchanged": True,
                "aborted_url": URL.removesuffix("/start") + "/abort-probe",
                "aborted_net_error": -3,
                "aborted_is_error_page": False,
                "permission_cancelled_matched": True,
                "permission_cancelled_code": 7,
            },
            "editable_state": {
                "invalid_handle": 2,
                "invalid_arg": 1,
                "before_status": 0,
                "before_editable": False,
                "after_status": 0,
                "after_editable": True,
            },
        }

        summary = self.verify(value)
        self.assertTrue(summary["dock_menu_verified"])
        self.assertTrue(summary["window_host_verified"])
        self.assertTrue(summary["navigation_lifecycle_verified"])
        self.assertTrue(summary["editable_state_verified"])

        bad_dock = copy.deepcopy(value)
        bad_dock["v2_extended_validation"]["dock_menu"]["has_chrome_profile_menu"] = True
        with self.assertRaisesRegex(ContractFailure, "RI_CAP_DOCK_MENU"):
            self.verify(bad_dock)

        bad_win = copy.deepcopy(value)
        bad_win["v2_extended_validation"]["wave1a_lifecycle"]["unexpected_nswindow_count"] = 1
        with self.assertRaisesRegex(ContractFailure, "Wave 1A"):
            self.verify(bad_win)

        bad_fav = copy.deepcopy(value)
        for ev in bad_fav["events"]:
            if ev["type"] == "favicon_changed":
                ev["page_url"] = ""
        with self.assertRaisesRegex(ContractFailure, "committed page_url"):
            self.verify(bad_fav)

        bad_edit = copy.deepcopy(value)
        bad_edit["v2_extended_validation"]["editable_state"]["after_editable"] = False
        with self.assertRaisesRegex(ContractFailure, "RI_CAP_EDITABLE_STATE"):
            self.verify(bad_edit)

    def test_wave1b_extensions_validate_write_and_verify_phases(self):
        icon_b64 = base64.b64encode(FAVICON_PNG).decode()
        write_val = report("write")
        write_val["sdk"]["capabilities"] = (1 << 33) | (1 << 34) | (1 << 35)
        write_val["sdk"]["v2_extended_api"] = {"extensions_api": True}
        write_val["v2_extended_validation"] = {
            "wave1b_extensions": {
                "invalid_profile": 2,
                "invalid_tab": 2,
                "invalid_popup": 2,
                "invalid_prompt_id": 7,
                "invalid_prompt_decision": 1,
                "invalid_menu_dismiss": 7,
                "install_status": 0,
                "install_completed": True,
                "extension_id": "a" * 32,
                "initial_snapshot": {
                    "name": "RiArc MV3 Smoke Extension",
                    "short_name": "RiArcMV3",
                    "version": "1.2.3",
                    "description": "Headless MV3 smoke extension",
                    "homepage_url": "https://example.com/riarc-mv3",
                    "enabled": True,
                    "unpacked": True,
                    "has_popup": True,
                    "has_options_page": True,
                    "action_enabled": True,
                    "badge_text": "42",
                    "icon_png_size": len(FAVICON_PNG),
                    "icon_png_base64": icon_b64,
                },
                "secondary_count": 0,
                "pin_status": 0,
                "move_pin_status": 0,
                "pinned_after_pin": True,
                "pinned_index_after_pin": 0,
                "content_script_value": "injected",
                "invoke_action_status": 0,
                "popup_handle_nonzero": True,
                "popup_opened": True,
                "popup_attach_status": 0,
                "popup_attached_nsview": True,
                "popup_focus_status": 0,
                "popup_resized": True,
                "popup_width": 420,
                "popup_height": 260,
                "badge_after_popup": "POP:1",
                "tabs_events_title": "TABS_EVENTS_OK",
                "popup_detach_status": 0,
                "popup_close_status": 0,
                "popup_closed": True,
                "action_menu_query_status": 0,
                "action_menu_item_count": 5,
                "action_menu_found_custom_item": True,
                "action_menu_execute_status": 0,
                "action_menu_dismiss_status": 0,
                "badge_after_action_menu": "MENU:riarc-action-item",
                "page_menu_received": True,
                "page_menu_found_custom_item": True,
                "page_menu_execute_status": 0,
                "badge_after_page_menu": "MENU:riarc-page-item",
                "tab_close_popup_invoke_status": 0,
                "tab_close_popup_handle_nonzero": True,
                "tab_close_popup_closed_received": True,
                "tab_close_popup_closed_tab": 0,
                "profile_close_prompt_open_status": 0,
                "profile_close_prompt_install_status": 0,
                "profile_close_prompt_uninstall_status": 0,
                "profile_close_with_pending_prompt_status": 0,
                "profile_close_stale_prompt_respond_status": 7,
                "profile_close_prompt_cancelled_received": True,
                "profile_close_prompt_cancelled_code": 7,
                "commands_list_status": 0,
                "smoke_command": {
                    "command_name": "smoke-cmd",
                    "description": "Run smoke command",
                    "shortcut": "⌘⇧U",
                },
                "command_dispatch_status": 0,
                "badge_after_command": "CMD",
                "smoke_global_command": {
                    "command_name": "smoke-global-cmd",
                    "description": "Run global smoke command",
                    "shortcut": "⌘⇧9",
                    "is_global": True,
                },
                "global_command_accel_status": 0,
                "global_command_accel_handled": True,
                "badge_after_global_command": "GCMD",
                "omnibox_open_status": 0,
                "omnibox_query_status": 0,
                "omnibox_found_candidate": True,
                "omnibox_accept_status": 0,
                "omnibox_close_status": 0,
                "badge_after_omnibox": "OMNI:testarg",
                "disable_status": 0,
                "enabled_after_disable": False,
                "enable_status": 0,
                "enabled_after_enable": True,
                "pinned_after_enable": True,
                "unexpected_nswindow_count": 0,
                "unexpected_nswindow_classes": [],
            }
        }
        summary = self.verify(write_val)
        self.assertTrue(summary["extensions_verified"])
        self.assertTrue(summary["extension_commands_verified"])
        self.assertTrue(summary["extension_omnibox_verified"])

        bad_popup = copy.deepcopy(write_val)
        bad_popup["v2_extended_validation"]["wave1b_extensions"]["badge_after_popup"] = "POP:0"
        with self.assertRaisesRegex(ContractFailure, "write-phase"):
            self.verify(bad_popup)

        bad_tabs_events = copy.deepcopy(write_val)
        bad_tabs_events["v2_extended_validation"]["wave1b_extensions"]["tabs_events_title"] = "TABS_EVENTS_BAD"
        with self.assertRaisesRegex(ContractFailure, "write-phase"):
            self.verify(bad_tabs_events)

        bad_omni = copy.deepcopy(write_val)
        bad_omni["v2_extended_validation"]["wave1b_extensions"]["badge_after_omnibox"] = "WRONG"
        with self.assertRaisesRegex(ContractFailure, "RI_CAP_EXTENSION_OMNIBOX"):
            self.verify(bad_omni)

        bad_tab_close_popup = copy.deepcopy(write_val)
        bad_tab_close_popup["v2_extended_validation"]["wave1b_extensions"]["tab_close_popup_closed_received"] = False
        with self.assertRaisesRegex(ContractFailure, "write-phase"):
            self.verify(bad_tab_close_popup)

        bad_profile_close_prompt = copy.deepcopy(write_val)
        bad_profile_close_prompt["v2_extended_validation"]["wave1b_extensions"]["profile_close_prompt_cancelled_received"] = False
        with self.assertRaisesRegex(ContractFailure, "write-phase"):
            self.verify(bad_profile_close_prompt)

        bad_global_cmd = copy.deepcopy(write_val)
        bad_global_cmd["v2_extended_validation"]["wave1b_extensions"]["global_command_accel_handled"] = False
        with self.assertRaisesRegex(ContractFailure, "RI_CAP_EXTENSION_COMMANDS"):
            self.verify(bad_global_cmd)

        verify_val = report("verify")
        verify_val["sdk"]["capabilities"] = (1 << 33) | (1 << 34) | (1 << 35)
        verify_val["sdk"]["v2_extended_api"] = {"extensions_api": True}
        verify_val["v2_extended_validation"] = {
            "wave1b_extensions": {
                "invalid_profile": 2,
                "invalid_tab": 2,
                "invalid_popup": 2,
                "invalid_prompt_id": 7,
                "invalid_prompt_decision": 1,
                "invalid_menu_dismiss": 7,
                "installed_after_restart": True,
                "enabled_after_restart": True,
                "pinned_after_restart": True,
                "pinned_index_after_restart": 0,
                "uninstall_prompt_1_status": 0,
                "uninstall_prompt": {
                    "kind": 2,
                    "extension_name": "RiArc MV3 Smoke Extension",
                    "title": "Remove \"RiArc MV3 Smoke Extension\"?",
                    "icon_png_size": len(FAVICON_PNG),
                },
                "prompt_unexpected_nswindow_count": 0,
                "uninstall_cancel_status": 0,
                "still_installed_after_cancel": True,
                "uninstall_prompt_2_status": 0,
                "uninstall_accept_status": 0,
                "uninstalled_after_accept": True,
                "unexpected_nswindow_count": 0,
                "unexpected_nswindow_classes": [],
            }
        }
        verify_summary = self.verify(verify_val)
        self.assertTrue(verify_summary["extensions_verified"])

        bad_pin = copy.deepcopy(verify_val)
        bad_pin["v2_extended_validation"]["wave1b_extensions"]["pinned_after_restart"] = False
        with self.assertRaisesRegex(ContractFailure, "verify-phase"):
            self.verify(bad_pin)

    def test_rejects_download_escaping_isolated_temp_directory(self):
        from pathlib import Path

        isolated_dir = Path("/tmp/riarc-contract-test/wave2a-downloads")
        ok_report = report("write")
        ok_report["events"].insert(10, event(
            "download_updated", 3,
            download={
                "download_id": 1,
                "file_name": "favicon.png",
                "state": 1,
                "target_path": str(isolated_dir / "favicon.png"),
            },
        ))
        verify_report(ok_report, "original", URL, storage_phase="write",
                      expected_download_dir=isolated_dir)

        escaped_report = report("write")
        escaped_report["events"].insert(10, event(
            "download_updated", 3,
            download={
                "download_id": 2,
                "file_name": "favicon.png",
                "state": 1,
                "target_path": "/Users/example/Downloads/favicon.png",
            },
        ))
        with self.assertRaisesRegex(ContractFailure, "escaped isolated temp directory"):
            verify_report(escaped_report, "original", URL, storage_phase="write",
                          expected_download_dir=isolated_dir)


if __name__ == "__main__":
    unittest.main()
