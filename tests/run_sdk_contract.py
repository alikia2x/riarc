#!/usr/bin/env python3
"""Run and verify the real native sample against the localhost SDK contract fixture.

The sample's ``--riarc-test-*`` mode must exercise a real SDK-created Chromium
view. This runner only supplies deterministic pages and validates the sample's
machine-readable report; it does not emulate a browser or count a fake backend.
"""

from __future__ import annotations

import argparse
import base64
import binascii
import hashlib
import json
import os
import re
import sqlite3
import signal
import subprocess
import sys
import tempfile
import time
import uuid
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

try:  # Support both direct script execution and importing as tests.run_sdk_contract.
    from .contract_fixture import ContractFixture, FAVICON_PNG
    from .source_boundary import chromium_include_violations, source_digest
except ImportError:
    from contract_fixture import ContractFixture, FAVICON_PNG
    from source_boundary import chromium_include_violations, source_digest


TIMEOUT_SECONDS = 120
REPO_ROOT = Path(__file__).resolve().parents[1]
GRACEFUL_EXIT_TIMEOUT_SECONDS = 20
PROCESS_GROUP_EXIT_TIMEOUT_SECONDS = 3
REQUIRED_TITLES = {"Riarc Contract Start", "Riarc Contract Next", "Riarc Fixture Popup"}


class ContractFailure(RuntimeError):
    pass


def verify_baseline(baseline: dict[str, Any], source_hashes: dict[str, str],
                    client_hash: str) -> dict[str, Any]:
    """Bind upgrade acceptance to a successful run recorded before the upgrade."""
    if (baseline.get("contract") != "riarc.chromium-sdk.v2"
            or baseline.get("status") != "smoke-pass"
            or baseline.get("mode") != "smoke"):
        raise ContractFailure("baseline must be a successful first-engine smoke report")
    builds = baseline.get("builds")
    if not isinstance(builds, list) or len(builds) != 1 or not isinstance(builds[0], dict):
        raise ContractFailure("baseline must identify exactly one original Chromium build")
    if str(builds[0].get("api_version")) != "2":
        raise ContractFailure("baseline does not use SDK API version 2")
    if baseline.get("client_dylib_sha256") != client_hash:
        raise ContractFailure("native client bytes changed since the first-engine baseline")
    if baseline.get("upper_source_sha256") != source_hashes:
        raise ContractFailure("frozen source roots or their contents changed since the first-engine baseline")
    return builds[0]


def _events(report: dict[str, Any]) -> list[dict[str, Any]]:
    events = report.get("events")
    if not isinstance(events, list) or not all(isinstance(item, dict) for item in events):
        raise ContractFailure("report must contain an events array of objects")
    return events


def _event_kind(event: dict[str, Any]) -> str:
    value = event.get("type", event.get("name", event.get("event", "")))
    return str(value).lower().replace("-", "_")


def _field(event: dict[str, Any], name: str) -> Any:
    if name in event:
        return event[name]
    payload = event.get("payload")
    return payload.get(name) if isinstance(payload, dict) else None


def _script_value(event: dict[str, Any]) -> Any:
    value = _field(event, "json")
    if isinstance(value, str):
        try:
            return json.loads(value)
        except json.JSONDecodeError as exc:
            raise ContractFailure("JavaScript callback returned invalid JSON") from exc
    return value


def _profile_value(event: dict[str, Any], expected: str | None) -> bool:
    value = _script_value(event)
    if not isinstance(value, dict) or value.get("storage") != expected:
        return False
    cookies = str(value.get("cookie", "")).split(";")
    profile_cookies = [cookie.strip() for cookie in cookies
                       if cookie.strip().startswith("riarc_sdk_profile=")]
    return profile_cookies == ([] if expected is None else [f"riarc_sdk_profile={expected}"])


def _parse_label_values(parser: argparse.ArgumentParser, values: list[str], option: str) -> dict[str, str]:
    parsed: dict[str, str] = {}
    for value in values:
        label, separator, expected = value.partition("=")
        if not separator or not label or not expected:
            parser.error(f"invalid {option} {value!r}; expected LABEL=VALUE")
        if label in parsed:
            parser.error(f"{option} repeats label {label!r}")
        parsed[label] = expected
    return parsed


def _verify_png_payload(payload: dict[str, Any], label: str) -> tuple[int, int]:
    size = payload.get("png_size")
    if not isinstance(size, int) or size <= 0:
        raise ContractFailure(f"{label} omitted a positive PNG byte count")
    try:
        png = base64.b64decode(payload.get("png_base64"), validate=True)
    except (TypeError, ValueError, binascii.Error) as exc:
        raise ContractFailure(f"{label} contains invalid base64 PNG data") from exc
    if len(png) != size:
        raise ContractFailure(f"{label} PNG byte count does not match its payload")
    if len(png) < 33 or not png.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"):
        raise ContractFailure(f"{label} payload is not a valid PNG")
    width = int.from_bytes(png[16:20], "big")
    height = int.from_bytes(png[20:24], "big")
    if width <= 0 or height <= 0:
        raise ContractFailure(f"{label} PNG has non-positive dimensions")
    if payload.get("pixel_width") != width or payload.get("pixel_height") != height:
        raise ContractFailure(
            f"{label} reported dimensions ({payload.get('pixel_width')}x{payload.get('pixel_height')}) "
            f"do not match PNG IHDR ({width}x{height})"
        )
    return width, height


def _is_path_within(child: str, parent: str) -> bool:
    if not child or not parent:
        return False
    try:
        child_real = Path(os.path.realpath(child))
        parent_real = Path(os.path.realpath(parent))
        return child_real == parent_real or child_real.is_relative_to(parent_real)
    except (OSError, ValueError):
        return False


def verify_report(report: dict[str, Any], label: str, expected_url: str,
                  expected_version: str | None = None,
                  expected_revision: str | None = None,
                  storage_phase: str = "write",
                  expected_download_dir: Path | None = None) -> dict[str, Any]:
    """Fail closed unless the report proves the required real-engine behaviors."""
    if report.get("schema_version") != 1:
        raise ContractFailure(f"unsupported/missing report schema version: {report.get('schema_version')!r}")
    lifecycle = report.get("lifecycle")
    if not isinstance(lifecycle, dict) or lifecycle.get("client_stop_complete") is not True:
        raise ContractFailure("report omitted the successful native client stop marker")
    sdk = report.get("sdk")
    if not isinstance(sdk, dict):
        raise ContractFailure("report must contain sdk metadata")
    engine_kind = str(sdk.get("engine", "")).lower()
    if engine_kind != "chromium":
        raise ContractFailure(f"expected real Chromium engine, got {engine_kind or 'missing'}")
    version = str(sdk.get("engine_version", "")).strip()
    revision = str(sdk.get("engine_revision", "")).strip()
    api_version = str(sdk.get("api_version", "")).strip()
    if not version or not revision or not api_version:
        raise ContractFailure("engine version, Chromium revision, and SDK API version are required")
    if api_version != "2":
        raise ContractFailure(f"expected SDK API version 2, got {api_version}")
    if report.get("storage_phase") != storage_phase:
        raise ContractFailure(f"expected storage phase {storage_phase}")
    if expected_version and version != expected_version:
        raise ContractFailure(f"{label} reports Chromium {version}, expected pinned version {expected_version}")
    if expected_revision and revision != expected_revision:
        raise ContractFailure(f"{label} reports Chromium revision {revision}, expected pin {expected_revision}")

    events = _events(report)
    kinds = [_event_kind(event) for event in events]
    v2_val_early = report.get("v2_extended_validation")
    stab_early = v2_val_early.get("stability") if isinstance(v2_val_early, dict) else None
    intentional_crash_tab = (
        str(stab_early.get("crash_tab"))
        if storage_phase == "write"
        and isinstance(stab_early, dict)
        and stab_early.get("crash_tab") not in (None, 0, "0")
        else None
    )
    terminated_events = [e for e, kind in zip(events, kinds) if kind == "renderer_terminated"]
    unexpected_terminated = [
        e for e in terminated_events
        if intentional_crash_tab is None or str(_field(e, "tab")) != intentional_crash_tab
    ]
    if unexpected_terminated:
        raise ContractFailure("renderer terminated during the contract run")
    if "callback_after_close" in kinds:
        raise ContractFailure("the SDK delivered a browser callback after its tab was closed")
    # Inspect ordering ourselves rather than trusting the client's diagnostic.
    closed_in_order: set[str] = set()
    sdk_tab_events = {"navigation_started", "navigation_finished", "navigation_committed",
                      "navigation_aborted", "navigation_state_changed", "title_changed",
                      "favicon_changed", "theme_color_changed", "script_result",
                      "permission_cancelled", "renderer_terminated", "close_requested"}
    for event, kind in zip(events, kinds):
        tab = str(_field(event, "tab"))
        if kind == "tab_closed" and str(_field(event, "code")) == "0":
            closed_in_order.add(tab)
        elif kind in sdk_tab_events and tab in closed_in_order:
            raise ContractFailure(f"SDK event {kind} followed successful close of tab {tab}")
    ready_profiles: set[str] = set()
    for event, kind in zip(events, kinds):
        if kind in {"profile_ready", "navigation_finished", "script_result", "popup_created"}:
            code = _field(event, "code")
            if code is None:
                raise ContractFailure(f"{kind} omitted its status code")
            try:
                if int(code) != 0:
                    raise ContractFailure(f"{kind} reported nonzero code {code}")
            except (TypeError, ValueError) as exc:
                raise ContractFailure(f"{kind} reported invalid status code {code!r}") from exc
        if kind == "profile_ready":
            profile = _field(event, "profile")
            if profile is not None:
                ready_profiles.add(str(profile))
    if len(ready_profiles) < 2:
        raise ContractFailure(f"expected two ready, distinct profiles; observed {sorted(ready_profiles)}")

    closed_tab_events = [e for e, kind in zip(events, kinds) if kind == "tab_closed"]
    closed_tab_ids = {str(_field(e, "tab")) for e in closed_tab_events
                      if str(_field(e, "code")) == "0"}
    if len(closed_tab_ids) != len(closed_tab_events):
        raise ContractFailure("one or more tab close operations failed or omitted a successful status")
    observed_tab_ids = {str(_field(e, "tab")) for e, kind in zip(events, kinds)
                        if kind in {"navigation_finished", "load_finished", "did_finish_navigation"}
                        and _field(e, "tab") is not None}
    if not observed_tab_ids.issubset(closed_tab_ids):
        raise ContractFailure(f"observed tabs were not all closed: {sorted(observed_tab_ids - closed_tab_ids)}")

    stale_handle_events = [e for e, kind in zip(events, kinds) if kind == "closed_handle_rejected"]
    stale_handle_ids = {str(_field(e, "tab")) for e in stale_handle_events
                        if str(_field(e, "code")) == "2"}
    if len(stale_handle_ids) != len(stale_handle_events) or stale_handle_ids != closed_tab_ids:
        raise ContractFailure("closed tab handles were not all rejected as invalid")

    probes = [e for e, k in zip(events, kinds) if k == "close_probe_submitted"]
    barriers = [e for e, k in zip(events, kinds) if k == "close_probe_barrier"]
    if (len(probes) != 1 or str(_field(probes[0], "code")) != "0"
            or len(barriers) != 1 or str(_field(barriers[0], "code")) != "0"):
        raise ContractFailure("tab-close probe and survivor callback barrier must both succeed")
    probe_tab = str(_field(probes[0], "tab"))
    barrier_tab = str(_field(barriers[0], "tab"))
    if (probe_tab not in closed_tab_ids or barrier_tab == probe_tab
            or str(_field(barriers[0], "closed_tab")) != probe_tab):
        raise ContractFailure("tab-close probe did not keep a distinct survivor tab")
    probe_index = events.index(probes[0])
    barrier_index = events.index(barriers[0])
    if not any(k == "tab_closed" and str(_field(e, "tab")) == probe_tab
               for e, k in zip(events[probe_index + 1:barrier_index],
                               kinds[probe_index + 1:barrier_index])):
        raise ContractFailure("survivor callback barrier did not follow the probed tab close")
    probe_profiles = {
        str(_field(e, "profile"))
        for e in events
        if str(_field(e, "tab")) in {probe_tab, barrier_tab} and _field(e, "profile") is not None
    }
    if any((k == "profile_closed" and str(_field(e, "profile")) in probe_profiles) or
           (k == "tab_closed" and str(_field(e, "tab")) == barrier_tab)
           for e, k in zip(events[:barrier_index], kinds[:barrier_index])):
        raise ContractFailure("Profile or survivor teardown masked tab-close callback cancellation")

    closed_profile_events = [e for e, kind in zip(events, kinds) if kind == "profile_closed"]
    closed_profile_ids = {str(_field(e, "profile")) for e in closed_profile_events
                          if str(_field(e, "code")) == "0"}
    if len(closed_profile_ids) != len(closed_profile_events) or not ready_profiles.issubset(closed_profile_ids):
        raise ContractFailure("one or more ready profiles failed to close cleanly")
    attached = [event for event, kind in zip(events, kinds) if kind in {"native_attached", "view_attached"}]
    if not attached:
        raise ContractFailure("no native NSView attachment event was reported")
    primary_tab = _field(attached[0], "tab")
    if primary_tab is None:
        raise ContractFailure("native attachment event omitted its tab handle")
    primary_tab = str(primary_tab)
    capabilities = sdk.get("capabilities", 0)
    if not isinstance(capabilities, int) or capabilities < 0:
        raise ContractFailure("SDK capabilities must be a nonnegative bitmask")
    favicon_verified = False
    for event, kind in zip(events, kinds):
        if kind != "favicon_changed":
            continue
        size = _field(event, "favicon_png_size")
        if not isinstance(size, int) or size < 0:
            raise ContractFailure("favicon event omitted its PNG byte count")
        try:
            png = base64.b64decode(_field(event, "favicon_png_base64"), validate=True)
        except (TypeError, ValueError, binascii.Error) as exc:
            raise ContractFailure("favicon event contains invalid base64 PNG data") from exc
        if len(png) != size:
            raise ContractFailure("favicon PNG byte count does not match its payload")
        if not size:
            continue
        if (len(png) < 33 or not png.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR")
                or int.from_bytes(png[16:20], "big") == 0 or int.from_bytes(png[20:24], "big") == 0):
            raise ContractFailure("favicon payload is not a PNG with positive dimensions")
        if str(_field(event, "tab")) == primary_tab:
            favicon_verified = True
    if capabilities & (1 << 6) and not favicon_verified:
        raise ContractFailure("RI_CAP_FAVICON was advertised without delivering the fixture favicon")
    site_clearing_verified = False
    if capabilities & (1 << 16):
        site_api = sdk.get("site_clearing_api")
        site_validation = report.get("site_clearing_validation")
        if site_validation is None:
            site_validation = sdk.get("site_clearing_validation")
        if (not isinstance(site_api, dict)
                or site_api.get("clear_site_data") is not True
                or site_api.get("clear_site_cache") is not True
                or site_api.get("clear_site_cookies") is not True):
            raise ContractFailure(
                "RI_CAP_SITE_DATA was advertised without exposing profile_clear_site_data, "
                "profile_clear_site_cache, and profile_clear_site_cookies"
            )
        if (not isinstance(site_validation, dict)
                or site_validation.get("invalid_origin_cache") != 1
                or site_validation.get("invalid_origin_cookies") != 1
                or site_validation.get("invalid_handle_cache") != 2
                or site_validation.get("invalid_handle_cookies") != 2):
            raise ContractFailure(
                "granular site clearing endpoints failed input/handle validation probes"
            )
        site_clearing_verified = True
    devtools_panels_verified = False
    devtools_hosting_verified = False
    permission_dismiss_verified = False
    theme_color_verified = False
    omnibar_metadata_verified = False
    page_capture_verified = False
    capture_resize_verified = False
    warm_view_pool_verified = False
    nav_state_dedup_verified = False
    security_info_verified = False
    navigation_stack_verified = False
    dock_menu_verified = False
    window_host_verified = False
    navigation_lifecycle_verified = False
    editable_state_verified = False
    extensions_verified = False
    extension_commands_verified = False
    extension_omnibox_verified = False
    v2_api = sdk.get("v2_extended_api")
    v2_val = report.get("v2_extended_validation")
    if capabilities & (1 << 20):
        if not isinstance(v2_api, dict) or v2_api.get("tab_devtools_action") is not True:
            raise ContractFailure("RI_CAP_DEVTOOLS_PANELS was advertised without exposing tab_devtools_action")
        dt = v2_val.get("devtools") if isinstance(v2_val, dict) else None
        if not isinstance(dt, dict) or dt.get("invalid_action") != 1 or dt.get("invalid_handle") != 2:
            raise ContractFailure("tab_devtools_action failed input/handle validation probes")
        devtools_panels_verified = True
    if capabilities & (1 << 22):
        if not isinstance(v2_api, dict) or v2_api.get("tab_get_security_info") is not True:
            raise ContractFailure("RI_CAP_SECURITY_INFO was advertised without exposing tab_get_security_info")
        sec = v2_val.get("security_info") if isinstance(v2_val, dict) else None
        sec_info = sec.get("info") if isinstance(sec, dict) else None
        if (not isinstance(sec, dict) or sec.get("status") != 0 or sec.get("invalid_handle") != 2
                or not isinstance(sec_info, dict) or sec_info.get("state") != 0
                or sec_info.get("has_cert_error") is not False
                or sec_info.get("has_mixed_content") is not False
                or sec_info.get("cert_count") != 0):
            raise ContractFailure(f"tab_get_security_info failed loopback/validation checks: {sec}")
        security_info_verified = True
    if capabilities & (1 << 23):
        if (not isinstance(v2_api, dict)
                or v2_api.get("tab_get_navigation_stack") is not True
                or v2_api.get("tab_go_to_navigation_index") is not True):
            raise ContractFailure("RI_CAP_NAVIGATION_STACK was advertised without exposing navigation stack APIs")
        nav = v2_val.get("navigation_stack") if isinstance(v2_val, dict) else None
        if (not isinstance(nav, dict) or nav.get("before_status") != 0 or nav.get("invalid_handle") != 2
                or nav.get("jump_negative") != 1 or nav.get("jump_out_of_bounds") != 1
                or nav.get("jump_invalid_handle") != 2 or nav.get("jump_0_status") != 0
                or nav.get("jump_1_status") != 0 or nav.get("after_jump_0_status") != 0
                or nav.get("after_jump_1_status") != 0):
            raise ContractFailure(f"navigation stack validation/jump status check failed: {nav}")
        before = nav.get("before")
        after0 = nav.get("after_jump_0")
        after1 = nav.get("after_jump_1")
        entries = before.get("entries") if isinstance(before, dict) else None
        if (not isinstance(before, dict) or before.get("current_index") != 1
                or not isinstance(entries, list) or len(entries) != 2
                or entries[0].get("index") != 0 or "/start" not in str(entries[0].get("url", ""))
                or entries[0].get("title") != "Riarc Contract Start"
                or entries[1].get("index") != 1 or "/next" not in str(entries[1].get("url", ""))
                or entries[1].get("title") != "Riarc Contract Next"
                or not isinstance(after0, dict) or after0.get("current_index") != 0
                or not isinstance(after1, dict) or after1.get("current_index") != 1):
            raise ContractFailure(f"navigation stack entries or index jumps did not match history: {nav}")
        navigation_stack_verified = True
    if capabilities & (1 << 21):
        if not isinstance(v2_api, dict) or v2_api.get("tab_capture_page") is not True:
            raise ContractFailure("RI_CAP_PAGE_CAPTURE was advertised without exposing tab_capture_page")
        cap = v2_val.get("page_capture") if isinstance(v2_val, dict) else None
        if (not isinstance(cap, dict) or cap.get("invalid_mode") != 1 or cap.get("invalid_clip") != 1
                or cap.get("invalid_portrait") != 1 or cap.get("invalid_handle") != 2
                or cap.get("portion_submit") != 0 or cap.get("full_page_submit") != 0
                or cap.get("portrait_submit") != 0 or cap.get("close_probe_status") != 0):
            raise ContractFailure(f"tab_capture_page validation or submission failed: {cap}")
        dims: dict[str, tuple[int, int]] = {}
        for mode_name in ("portion", "full_page", "portrait"):
            mode_res = cap.get(mode_name)
            if not isinstance(mode_res, dict) or mode_res.get("status") != 0:
                raise ContractFailure(f"tab_capture_page {mode_name} did not succeed: {mode_res}")
            w, h = _verify_png_payload(mode_res, f"page_capture.{mode_name}")
            dims[mode_name] = (w, h)
            if mode_name == "portrait" and not (h > w):
                raise ContractFailure(
                    f"page_capture.portrait did not produce portrait dimensions ({w}x{h})"
                )
        restored = cap.get("post_portrait_viewport")
        if (not isinstance(restored, dict)
                or not isinstance(restored.get("width"), (int, float))
                or not isinstance(restored.get("height"), (int, float))
                or not (restored["width"] > restored["height"])):
            raise ContractFailure(
                f"portrait capture did not restore live landscape viewport layout: {restored}"
            )
        if dims["full_page"][1] <= restored["height"]:
            raise ContractFailure(
                f"page_capture.full_page did not capture beyond viewport height "
                f"({dims['full_page'][1]} <= {restored['height']})"
            )
        if capabilities & (1 << 28):
            if (cap.get("invalid_resize") != 1
                    or cap.get("invalid_resize_negative") != 1
                    or cap.get("invalid_resize_full_page") != 1
                    or cap.get("invalid_resize_portrait") != 1
                    or cap.get("resized_submit") != 0
                    or cap.get("legacy_struct_size_submit") != 0):
                raise ContractFailure(
                    f"RI_CAP_CAPTURE_RESIZE validation or submission failed: {cap}"
                )
            resized = cap.get("resized")
            if not isinstance(resized, dict) or resized.get("status") != 0:
                raise ContractFailure(f"page_capture.resized did not succeed: {resized}")
            rw, rh = _verify_png_payload(resized, "page_capture.resized")
            if (rw, rh) != (320, 180):
                raise ContractFailure(
                    f"page_capture.resized did not match requested 320x180 dimensions ({rw}x{rh})"
                )
            legacy = cap.get("legacy")
            if not isinstance(legacy, dict) or legacy.get("status") != 0:
                raise ContractFailure(f"page_capture.legacy did not succeed: {legacy}")
            _verify_png_payload(legacy, "page_capture.legacy")
            capture_resize_verified = True
        page_capture_verified = True
    if capabilities & (1 << 28):
        pool = v2_val.get("warm_view_pool") if isinstance(v2_val, dict) else None
        expected_pool = {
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
        }
        if not isinstance(pool, dict) or any(pool.get(k) != v for k, v in expected_pool.items()):
            raise ContractFailure(f"warm_view_pool idempotent attach/hide/show probe failed: {pool}")
        warm_view_pool_verified = True
    if capabilities & (1 << 24):
        required_dt_apis = (
            "tab_get_devtools_state",
            "tab_attach_devtools",
            "tab_set_devtools_visible",
            "tab_focus_devtools",
            "tab_devtools_set_dock_side",
            "tab_devtools_execute_edit_command",
            "tab_cancel_capture",
            "profile_delete_data",
            "tab_exit_fullscreen",
        )
        if not isinstance(v2_api, dict) or any(v2_api.get(name) is not True for name in required_dt_apis):
            raise ContractFailure("RI_CAP_DEVTOOLS_HOSTING was advertised without exposing all hosting and P0 APIs")
        dt_host = v2_val.get("devtools_hosting") if isinstance(v2_val, dict) else None
        if not isinstance(dt_host, dict):
            raise ContractFailure("RI_CAP_DEVTOOLS_HOSTING missing devtools_hosting validation block")
        expected_codes = {
            "state_closed_status": 0,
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
            "disposable_close_status": 0,
            "delete_profile_status": 0,
            "open_status": 0,
            "attach_status": 0,
            "state_open_status": 0,
            "visible_status": 0,
            "focus_status": 0,
            "edit_status": 0,
            "edit_invalid_status": 1,
            "dock_bottom_status": 0,
            "dock_undocked_status": 0,
            "detach_status": 0,
            "close_status": 0,
            "state_after_close_status": 0,
        }
        for key, expected_code in expected_codes.items():
            if dt_host.get(key) != expected_code:
                raise ContractFailure(
                    f"devtools_hosting.{key} expected {expected_code}, got {dt_host.get(key)!r}: {dt_host}"
                )
        state_closed = dt_host.get("state_closed")
        state_open = dt_host.get("state_open")
        state_bottom = dt_host.get("state_bottom")
        state_undocked = dt_host.get("state_undocked")
        state_after_close = dt_host.get("state_after_close")
        if (not isinstance(state_closed, dict) or state_closed.get("is_open") is not False
                or dt_host.get("attached_nsview") is not True
                or not isinstance(state_open, dict) or state_open.get("is_open") is not True
                or state_open.get("is_docked") is not True
                or state_open.get("dock_side") != 1
                or not isinstance(state_bottom, dict) or state_bottom.get("dock_side") != 2
                or not isinstance(state_undocked, dict) or state_undocked.get("is_docked") is not False
                or state_undocked.get("dock_side") != 0
                or not isinstance(state_after_close, dict) or state_after_close.get("is_open") is not False
                or dt_host.get("cancelled_capture_fired") is not False):
            raise ContractFailure(f"devtools_hosting state transitions or cancel probe failed: {dt_host}")
        if storage_phase == "write":
            if (dt_host.get("notification_permission_type") != 2
                    or dt_host.get("notification_permission_respond_status") != 0):
                raise ContractFailure(
                    f"PermissionRequestManager bridge did not emit/resolve notification permission request: {dt_host}"
                )
        devtools_hosting_verified = True
    if capabilities & (1 << 25):
        perm = v2_val.get("permission_dismiss") if isinstance(v2_val, dict) else None
        if (not isinstance(perm, dict)
                or perm.get("invalid_handle") != 2
                or perm.get("invalid_decision") != 1):
            raise ContractFailure(f"RI_PERMISSION_DISMISS validation failed: {perm}")
        if storage_phase == "write":
            if (perm.get("dismiss_status") != 0
                    or perm.get("setting_after_dismiss_status") != 0
                    or perm.get("setting_after_dismiss") != 0):
                raise ContractFailure(
                    f"RI_PERMISSION_DISMISS did not leave site permission in ASK state: {perm}"
                )
        permission_dismiss_verified = True
    if capabilities & (1 << 26):
        if not isinstance(v2_api, dict) or v2_api.get("tab_get_theme_color") is not True:
            raise ContractFailure("RI_CAP_THEME_COLOR was advertised without exposing tab_get_theme_color")
        tc = v2_val.get("theme_color") if isinstance(v2_val, dict) else None
        color = tc.get("color") if isinstance(tc, dict) else None
        if (not isinstance(tc, dict)
                or tc.get("status") != 0
                or tc.get("invalid_handle") != 2
                or tc.get("invalid_arg") != 1
                or not isinstance(color, dict)
                or color.get("has_color") is not True
                or color.get("has_theme_color") is not False
                or color.get("has_background_color") is not True
                or (color.get("r"), color.get("g"), color.get("b"), color.get("a")) != (0x20, 0x24, 0x28, 0xFF)
                or (color.get("background_r"), color.get("background_g"),
                    color.get("background_b"), color.get("background_a")) != (0x20, 0x24, 0x28, 0xFF)):
            raise ContractFailure(f"tab_get_theme_color failed validation or /next background color check: {tc}")
        tc_events = [
            _field(e, "theme_color")
            for e, kind in zip(events, kinds)
            if kind == "theme_color_changed" and str(_field(e, "tab")) == primary_tab
            and isinstance(_field(e, "theme_color"), dict)
        ]
        saw_start_theme = any(
            c.get("has_color") is True
            and c.get("has_theme_color") is True
            and (c.get("theme_r"), c.get("theme_g"), c.get("theme_b"), c.get("theme_a")) == (0x12, 0x34, 0x56, 0xFF)
            and (c.get("r"), c.get("g"), c.get("b"), c.get("a")) == (0x12, 0x34, 0x56, 0xFF)
            for c in tc_events
        )
        saw_next_bg = any(
            c.get("has_color") is True
            and c.get("has_theme_color") is False
            and c.get("has_background_color") is True
            and (c.get("r"), c.get("g"), c.get("b"), c.get("a")) == (0x20, 0x24, 0x28, 0xFF)
            for c in tc_events
        )
        if not saw_start_theme or not saw_next_bg:
            raise ContractFailure(
                f"RI_THEME_COLOR_CHANGED did not report both /start theme-color and /next background color: {tc_events}"
            )
        theme_color_verified = True
    if capabilities & (1 << 27):
        omni = v2_val.get("omnibar_metadata") if isinstance(v2_val, dict) else None
        if (not isinstance(omni, dict)
                or omni.get("open_status") != 0
                or omni.get("search_query_status") != 0
                or omni.get("url_query_status") != 0
                or omni.get("close_status") != 0):
            raise ContractFailure(f"omnibar metadata session lifecycle failed: {omni}")
        for snap_key, expected_cats in (("search_snapshot", {4}), ("url_snapshot", {1, 2})):
            snap = omni.get(snap_key)
            candidates = snap.get("candidates") if isinstance(snap, dict) else None
            if (not isinstance(snap, dict)
                    or snap.get("done") is not True
                    or snap.get("has_metadata") is not True
                    or not isinstance(snap.get("struct_size"), int)
                    or snap.get("struct_size", 0) < 56
                    or not isinstance(snap.get("candidate_struct_size"), int)
                    or snap.get("candidate_struct_size", 0) < 64
                    or not isinstance(candidates, list)
                    or not candidates):
                raise ContractFailure(f"omnibar_metadata.{snap_key} missing metadata or candidates: {snap}")
            for cand in candidates:
                if (not isinstance(cand, dict)
                        or not isinstance(cand.get("inline_autocompletion"), str)
                        or cand.get("category") not in {0, 1, 2, 3, 4}):
                    raise ContractFailure(f"omnibar_metadata.{snap_key} has invalid candidate metadata: {cand}")
            if not any(cand.get("category") in expected_cats for cand in candidates):
                raise ContractFailure(
                    f"omnibar_metadata.{snap_key} did not contain expected category {expected_cats}: {candidates}"
                )
            if snap_key == "url_snapshot" and not any(
                cand.get("category") == 2 and cand.get("inline_autocompletion") == "art"
                for cand in candidates
            ):
                raise ContractFailure(
                    f"omnibar_metadata.url_snapshot did not report history inline_autocompletion='art': {candidates}"
                )
        omnibar_metadata_verified = True
    if capabilities & (1 << 29):
        if not isinstance(v2_api, dict) or v2_api.get("set_dock_menu_callback") is not True:
            raise ContractFailure("RI_CAP_DOCK_MENU was advertised without exposing set_dock_menu_callback")
        dock = v2_val.get("dock_menu") if isinstance(v2_val, dict) else None
        if (not isinstance(dock, dict)
                or dock.get("set_status") != 0
                or dock.get("clear_status") != 0
                or dock.get("has_client_item") is not True
                or dock.get("has_chrome_profile_menu") is not False
                or dock.get("cleared_returns_nil") is not True):
            raise ContractFailure(f"RI_CAP_DOCK_MENU provider or Chrome menu suppression check failed: {dock}")
        dock_menu_verified = True
    if capabilities & (1 << 30):
        required_win_apis = ("window_register", "window_unregister", "window_set_active", "window_sync_tabs")
        if not isinstance(v2_api, dict) or any(v2_api.get(name) is not True for name in required_win_apis):
            raise ContractFailure("RI_CAP_WINDOW_HOST was advertised without exposing window host APIs")
        win = v2_val.get("window_host") if isinstance(v2_val, dict) else None
        expected_win = {
            "invalid_profile": 2,
            "invalid_active": 2,
            "invalid_sync": 2,
            "invalid_unregister": 2,
            "register_status": 0,
            "set_active_status": 0,
            "sync_status": 0,
            "unregister_status": 0,
        }
        if not isinstance(win, dict) or any(win.get(k) != v for k, v in expected_win.items()):
            raise ContractFailure(f"RI_CAP_WINDOW_HOST lifecycle or validation probe failed: {win}")
        window_host_verified = True
    if capabilities & (1 << 31):
        committed_primary = [
            e for e, kind in zip(events, kinds)
            if kind == "navigation_committed" and str(_field(e, "tab")) == primary_tab
        ]
        if not any(
            isinstance(_field(e, "navigation"), dict)
            and _field(e, "navigation").get("document_epoch", 0) > 0
            and _field(e, "navigation").get("is_same_document") is False
            and _field(e, "navigation").get("is_error_page") is False
            and _field(e, "navigation").get("net_error_code") == 0
            and "/start" in str(_field(e, "url") or "")
            for e in committed_primary
        ):
            raise ContractFailure("RI_CAP_NAVIGATION_LIFECYCLE did not deliver primary navigation_committed payload")
        favicon_page_urls = [
            str(_field(e, "page_url") or "")
            for e, kind in zip(events, kinds)
            if kind == "favicon_changed" and str(_field(e, "tab")) == primary_tab
            and int(_field(e, "favicon_png_size") or 0) > 0
        ]
        if not any(expected_url.removesuffix("/start") in page_url for page_url in favicon_page_urls):
            raise ContractFailure(
                f"RI_FAVICON_CHANGED did not include committed page_url matching fixture: {favicon_page_urls}"
            )
        life = v2_val.get("wave1a_lifecycle") if isinstance(v2_val, dict) else None
        if (not isinstance(life, dict)
                or life.get("clear_cache_status") != 0
                or life.get("site_data_cleared_code") != 0
                or life.get("site_data_cleared_scope") != 1
                or life.get("delete_history_status") != 0
                or life.get("history_cleared_code") != 0
                or life.get("history_cleared_all") != 0
                or life.get("settings_committed") is not True
                or life.get("settings_error_page") is not False
                or life.get("settings_finished_code") != 0
                or not str(life.get("settings_url") or "").startswith("chrome://settings")
                or life.get("extensions_committed") is not True
                or life.get("extensions_error_page") is not False
                or life.get("extensions_finished_code") != 0
                or not str(life.get("extensions_url") or "").startswith("chrome://extensions")
                or life.get("unexpected_nswindow_count") != 0
                or life.get("unexpected_nswindow_classes") != []
                or life.get("same_document_committed") is not True
                or life.get("same_document_epoch_unchanged") is not True
                or "/abort-probe" not in str(life.get("aborted_url") or "")
                or not isinstance(life.get("aborted_net_error"), int)
                or life.get("aborted_net_error") == 0
                or life.get("aborted_is_error_page") is not False):
            raise ContractFailure(f"Wave 1A WebUI/navigation/async-clear probe failed: {life}")
        if storage_phase == "write":
            if (life.get("permission_cancelled_matched") is not True
                    or life.get("permission_cancelled_code") != 7):
                raise ContractFailure(
                    f"RI_PERMISSION_CANCELLED did not fire on navigation away from pending prompt: {life}"
                )
        navigation_lifecycle_verified = True
    if capabilities & (1 << 32):
        if not isinstance(v2_api, dict) or v2_api.get("tab_is_focused_element_editable") is not True:
            raise ContractFailure("RI_CAP_EDITABLE_STATE was advertised without exposing tab_is_focused_element_editable")
        edit = v2_val.get("editable_state") if isinstance(v2_val, dict) else None
        if (not isinstance(edit, dict)
                or edit.get("invalid_handle") != 2
                or edit.get("invalid_arg") != 1
                or edit.get("before_status") != 0
                or edit.get("before_editable") is not False
                or edit.get("after_status") != 0
                or edit.get("after_editable") is not True):
            raise ContractFailure(f"RI_CAP_EDITABLE_STATE probe failed: {edit}")
        editable_state_verified = True
    if capabilities & (1 << 33):
        if not isinstance(v2_api, dict) or v2_api.get("extensions_api") is not True:
            raise ContractFailure("RI_CAP_EXTENSIONS was advertised without exposing all extension APIs")
        ext = v2_val.get("wave1b_extensions") if isinstance(v2_val, dict) else None
        if (not isinstance(ext, dict)
                or ext.get("invalid_profile") != 2
                or ext.get("invalid_tab") != 2
                or ext.get("invalid_popup") != 2
                or ext.get("invalid_prompt_id") != 7
                or ext.get("invalid_prompt_decision") != 1
                or ext.get("invalid_menu_dismiss") != 7):
            raise ContractFailure(f"RI_CAP_EXTENSIONS input/handle validation probe failed: {ext}")
        if storage_phase == "write":
            snap = ext.get("initial_snapshot")
            if (ext.get("install_status") != 0
                    or ext.get("install_completed") is not True
                    or not ext.get("extension_id")
                    or not isinstance(snap, dict)
                    or snap.get("name") != "RiArc MV3 Smoke Extension"
                    or snap.get("short_name") != "RiArcMV3"
                    or snap.get("version") != "1.2.3"
                    or snap.get("description") != "Headless MV3 smoke extension"
                    or snap.get("homepage_url") != "https://example.com/riarc-mv3"
                    or snap.get("enabled") is not True
                    or snap.get("unpacked") is not True
                    or snap.get("has_popup") is not True
                    or snap.get("has_options_page") is not True
                    or snap.get("action_enabled") is not True
                    or snap.get("badge_text") != "42"
                    or ext.get("secondary_count") != 0
                    or ext.get("pin_status") != 0
                    or ext.get("move_pin_status") != 0
                    or ext.get("pinned_after_pin") is not True
                    or ext.get("pinned_index_after_pin") != 0
                    or ext.get("content_script_value") != "injected"
                    or ext.get("invoke_action_status") != 0
                    or ext.get("popup_handle_nonzero") is not True
                    or ext.get("popup_opened") is not True
                    or ext.get("popup_attach_status") != 0
                    or ext.get("popup_attached_nsview") is not True
                    or ext.get("popup_focus_status") != 0
                    or ext.get("popup_resized") is not True
                    or not (25 <= int(ext.get("popup_width") or 0) <= 800)
                    or not (25 <= int(ext.get("popup_height") or 0) <= 600)
                    or ext.get("badge_after_popup") != "POP:1"
                    or ext.get("tabs_events_title") != "TABS_EVENTS_OK"
                    or ext.get("popup_detach_status") != 0
                    or ext.get("popup_close_status") != 0
                    or ext.get("popup_closed") is not True
                    or ext.get("action_menu_query_status") != 0
                    or int(ext.get("action_menu_item_count") or 0) <= 0
                    or ext.get("action_menu_found_custom_item") is not True
                    or ext.get("action_menu_execute_status") != 0
                    or ext.get("action_menu_dismiss_status") != 0
                    or ext.get("badge_after_action_menu") != "MENU:riarc-action-item"
                    or ext.get("page_menu_received") is not True
                    or ext.get("page_menu_found_custom_item") is not True
                    or ext.get("page_menu_execute_status") != 0
                    or ext.get("badge_after_page_menu") != "MENU:riarc-page-item"
                    or ext.get("tab_close_popup_invoke_status") != 0
                    or ext.get("tab_close_popup_handle_nonzero") is not True
                    or ext.get("tab_close_popup_closed_received") is not True
                    or ext.get("tab_close_popup_closed_tab") != 0
                    or ext.get("profile_close_prompt_open_status") != 0
                    or ext.get("profile_close_prompt_install_status") != 0
                    or ext.get("profile_close_prompt_uninstall_status") != 0
                    or ext.get("profile_close_with_pending_prompt_status") != 0
                    or ext.get("profile_close_stale_prompt_respond_status") != 7
                    or ext.get("profile_close_prompt_cancelled_received") is not True
                    or ext.get("profile_close_prompt_cancelled_code") != 7
                    or ext.get("disable_status") != 0
                    or ext.get("enabled_after_disable") is not False
                    or ext.get("enable_status") != 0
                    or ext.get("enabled_after_enable") is not True
                    or ext.get("pinned_after_enable") is not True
                    or ext.get("unexpected_nswindow_count") != 0
                    or ext.get("unexpected_nswindow_classes") != []):
                raise ContractFailure(f"Wave 1B MV3 extension write-phase probe failed: {ext}")
            icon_size = snap.get("icon_png_size")
            if not isinstance(icon_size, int) or icon_size <= 0:
                raise ContractFailure(f"Wave 1B extension snapshot omitted PNG icon: {snap}")
            try:
                icon_png = base64.b64decode(snap.get("icon_png_base64"), validate=True)
            except (TypeError, ValueError, binascii.Error) as exc:
                raise ContractFailure("Wave 1B extension snapshot icon is invalid base64 PNG") from exc
            if (len(icon_png) != icon_size or len(icon_png) < 33
                    or not icon_png.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR")
                    or int.from_bytes(icon_png[16:20], "big") == 0
                    or int.from_bytes(icon_png[20:24], "big") == 0):
                raise ContractFailure("Wave 1B extension snapshot icon is not a valid PNG")
            if capabilities & (1 << 34):
                cmd = ext.get("smoke_command")
                gcmd = ext.get("smoke_global_command")
                if (ext.get("commands_list_status") != 0
                        or not isinstance(cmd, dict)
                        or cmd.get("command_name") != "smoke-cmd"
                        or cmd.get("description") != "Run smoke command"
                        or not cmd.get("shortcut")
                        or ext.get("command_dispatch_status") != 0
                        or ext.get("badge_after_command") != "CMD"
                        or not isinstance(gcmd, dict)
                        or gcmd.get("command_name") != "smoke-global-cmd"
                        or gcmd.get("is_global") is not True
                        or not gcmd.get("shortcut")
                        or ext.get("global_command_accel_status") != 0
                        or ext.get("global_command_accel_handled") is not True
                        or ext.get("badge_after_global_command") != "GCMD"):
                    raise ContractFailure(f"RI_CAP_EXTENSION_COMMANDS probe failed: {ext}")
                extension_commands_verified = True
            if capabilities & (1 << 35):
                if (ext.get("omnibox_open_status") != 0
                        or ext.get("omnibox_query_status") != 0
                        or ext.get("omnibox_found_candidate") is not True
                        or ext.get("omnibox_accept_status") != 0
                        or ext.get("omnibox_close_status") != 0
                        or ext.get("badge_after_omnibox") != "OMNI:testarg"):
                    raise ContractFailure(f"RI_CAP_EXTENSION_OMNIBOX probe failed: {ext}")
                extension_omnibox_verified = True
        else:
            prompt = ext.get("uninstall_prompt")
            if (ext.get("installed_after_restart") is not True
                    or ext.get("enabled_after_restart") is not True
                    or ext.get("pinned_after_restart") is not True
                    or ext.get("pinned_index_after_restart") != 0
                    or ext.get("uninstall_prompt_1_status") != 0
                    or not isinstance(prompt, dict)
                    or prompt.get("kind") != 2
                    or prompt.get("extension_name") != "RiArc MV3 Smoke Extension"
                    or not prompt.get("title")
                    or int(prompt.get("icon_png_size") or 0) <= 0
                    or ext.get("prompt_unexpected_nswindow_count") != 0
                    or ext.get("uninstall_cancel_status") != 0
                    or ext.get("still_installed_after_cancel") is not True
                    or ext.get("uninstall_prompt_2_status") != 0
                    or ext.get("uninstall_accept_status") != 0
                    or ext.get("uninstalled_after_accept") is not True
                    or ext.get("unexpected_nswindow_count") != 0
                    or ext.get("unexpected_nswindow_classes") != []):
                raise ContractFailure(f"Wave 1B MV3 extension verify-phase probe failed: {ext}")
            if capabilities & (1 << 34):
                extension_commands_verified = True
            if capabilities & (1 << 35):
                extension_omnibox_verified = True
        extensions_verified = True
    unlimited_history_verified = False
    browser_import_verified = False
    if capabilities & (1 << 37):
        imp = v2_val.get("browser_import") if isinstance(v2_val, dict) else None
        if not isinstance(imp, dict):
            raise ContractFailure("RI_CAP_BROWSER_IMPORT advertised without browser_import validation")
        if (not (capabilities & (1 << 36))
                or imp.get("invalid_handle_history") != 2
                or imp.get("unexpected_nswindow_count") != 0
                or imp.get("unexpected_nswindow_classes") != []):
            raise ContractFailure(f"RI_CAP_BROWSER_IMPORT base validation failed: {imp}")
        fav_query = imp.get("favicon_query")
        if (imp.get("favicon_session_open") != 0
                or imp.get("favicon_query_submit") != 0
                or not isinstance(fav_query, dict)
                or fav_query.get("found") is not True
                or int(fav_query.get("png_size") or 0) <= 0):
            raise ContractFailure(f"Dormant favicon resolution failed: {imp}")
        try:
            fav_png = base64.b64decode(fav_query.get("png_base64"), validate=True)
        except (TypeError, ValueError, binascii.Error) as exc:
            raise ContractFailure("Dormant favicon PNG is invalid base64") from exc
        if (len(fav_png) != fav_query.get("png_size") or len(fav_png) < 33
                or not fav_png.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR")):
            raise ContractFailure("Dormant favicon response is not a valid PNG")
        if (imp.get("history_session_open") != 0
                or imp.get("history_query_submit") != 0
                or imp.get("history_query_found_200d") is not True
                or imp.get("history_query_found_400d") is not True):
            raise ContractFailure(f"Unlimited history (>180 days) query verification failed: {imp}")
        if storage_phase == "write":
            h1 = imp.get("history_first") or {}
            h2 = imp.get("history_dedup") or {}
            f1 = imp.get("favicon_import") or {}
            p1 = imp.get("password_import") or {}
            c1 = imp.get("cookie_import") or {}
            s1 = imp.get("search_engine_import") or {}
            s2 = imp.get("search_engine_dedup") or {}
            a1 = imp.get("autofill_import") or {}
            e1 = imp.get("extension_import") or {}
            cancel_res = imp.get("cancel_probe_callback_result") or {}
            if (imp.get("history_submit") != 0
                    or h1.get("status") != 0 or h1.get("imported_count") != 2
                    or h1.get("skipped_count") != 0 or h1.get("failed_count") != 1
                    or imp.get("history_dedup_submit") != 0
                    or h2.get("status") != 0 or h2.get("imported_count") != 0
                    or h2.get("skipped_count") != 2 or h2.get("failed_count") != 0
                    or imp.get("favicon_submit") != 0
                    or f1.get("status") != 0 or f1.get("imported_count") != 1
                    or f1.get("failed_count") != 1
                    or imp.get("password_submit") != 0
                    or p1.get("status") != 0 or p1.get("imported_count") != 2
                    or p1.get("failed_count") != 1
                    or imp.get("cookie_submit") != 0
                    or c1.get("status") != 0 or c1.get("imported_count") != 3
                    or c1.get("skipped_count") != 1 or c1.get("failed_count") != 2
                    or imp.get("cookie_visible_write") is not True
                    or imp.get("search_engine_submit") != 0
                    or s1.get("status") != 0 or s1.get("imported_count") != 2
                    or s1.get("failed_count") != 1
                    or imp.get("search_engine_dedup_submit") != 0
                    or s2.get("status") != 0 or s2.get("imported_count") != 0
                    or s2.get("skipped_count") != 1 or s2.get("failed_count") != 0
                    or imp.get("autofill_submit") != 0
                    or a1.get("status") != 0 or a1.get("imported_count") != 2
                    or a1.get("skipped_count") != 0 or a1.get("failed_count") != 2
                    or imp.get("extension_submit") != 0
                    or e1.get("status") != 0 or e1.get("imported_count") != 1
                    or e1.get("skipped_count") != 1 or e1.get("failed_count") != 4
                    or imp.get("cancel_profile_open") != 0
                    or imp.get("cancel_probe_submit") != 0
                    or imp.get("cancel_probe_close") != 0
                    or imp.get("cancel_probe_callback_fired") is not True
                    or imp.get("cancel_probe_callback_count") != 1
                    or cancel_res.get("status") != 7):
                raise ContractFailure(f"Browser import write-phase probe failed: {imp}")
        else:
            p_dup = imp.get("password_verify_dedup") or {}
            s_dup = imp.get("search_engine_verify_dedup") or {}
            a_dup = imp.get("autofill_verify_dedup") or {}
            if (imp.get("cookie_persisted_verify") is not True
                    or imp.get("password_verify_submit") != 0
                    or p_dup.get("status") != 0 or p_dup.get("imported_count") != 0
                    or p_dup.get("skipped_count") != 1
                    or imp.get("search_engine_verify_submit") != 0
                    or s_dup.get("status") != 0 or s_dup.get("imported_count") != 0
                    or s_dup.get("skipped_count") != 1
                    or imp.get("autofill_verify_submit") != 0
                    or a_dup.get("status") != 0 or a_dup.get("imported_count") != 0
                    or a_dup.get("skipped_count") != 2):
                raise ContractFailure(f"Browser import verify-phase restart probe failed: {imp}")
        unlimited_history_verified = True
        browser_import_verified = True
    stability_verified = False
    stab = v2_val.get("stability") if isinstance(v2_val, dict) else None
    if storage_phase == "write" and isinstance(stab, dict):
        if stab.get("about_menu_validated") is not True:
            raise ContractFailure(f"About RiArc menu item validation failed in SDK mode: {stab}")
        recovery = stab.get("post_crash_recovery") or {}
        perm_res = stab.get("unsupported_permission_result") or {}
        if (stab.get("profile_open_status") != 0
                or stab.get("crash_tab_created") is not True
                or stab.get("pre_crash_page") != "start"
                or stab.get("crash_nav_status") != 0
                or stab.get("crash_terminated") is not True
                or stab.get("crash_exit_reason") not in {2, 3, 4, 5}
                or stab.get("eval_while_dead_status") != 4
                or stab.get("crash_reload_status") != 0
                or recovery.get("page") != "start"
                or recovery.get("interactive") is not True
                or len(terminated_events) != 1):
            raise ContractFailure(f"Renderer crash and recovery probe failed: {stab}")
        if (perm_res.get("ready") != "complete"
                or perm_res.get("midi_state") not in {"rejected", "resolved", "unavailable"}):
            raise ContractFailure(f"MIDI sysex permission routing probe failed: {stab}")
        if (stab.get("churn_tab_cycles") != 10
                or stab.get("churn_tab_closed_ok") != 10
                or stab.get("churn_tab_stale_ok") != 10):
            raise ContractFailure(f"Tab lifecycle churn probe failed: {stab}")
        if (stab.get("churn_devtools_cycles") != 6
                or stab.get("churn_devtools_open_ok") != 6
                or stab.get("churn_devtools_dock_ok") != 12
                or stab.get("churn_devtools_close_ok") != 6
                or stab.get("churn_devtools_final_state_status") != 0
                or stab.get("churn_devtools_final_open") is not False):
            raise ContractFailure(f"DevTools lifecycle churn probe failed: {stab}")
        if stab.get("churn_popup_tested") is True:
            if (stab.get("churn_popup_cycles") != 6
                    or stab.get("churn_popup_invoke_ok") != 6
                    or stab.get("churn_popup_attach_ok") != 6
                    or stab.get("churn_popup_detach_ok") != 6
                    or stab.get("churn_popup_close_ok") != 6
                    or stab.get("churn_popup_stale_ok") != 6
                    or stab.get("churn_popup_opened_events") != 6
                    or stab.get("churn_popup_closed_events") != 6):
                raise ContractFailure(f"Extension popup churn probe failed: {stab}")
        if (stab.get("crash_tab_closed") is not True
                or stab.get("crash_tab_stale_reload") != 2
                or stab.get("profile_close_status") != 0
                or stab.get("profile_stale_close_status") != 2
                or stab.get("profile_delete_status") != 0
                or stab.get("unexpected_nswindow_count") != 0):
            raise ContractFailure(f"Stability teardown or window leak check failed: {stab}")
        stability_verified = True
    wave2a_verified = False
    w2a = v2_val.get("wave2a") if isinstance(v2_val, dict) else None
    if storage_phase == "write" and isinstance(w2a, dict):
        if (w2a.get("download_prefs_default_status") != 0
                or not w2a.get("download_prefs_default_dir")
                or w2a.get("download_prefs_set_prompt1_status") != 0
                or w2a.get("download_prefs_get1_status") != 0
                or w2a.get("download_prefs_read_dir") != w2a.get("download_prefs_expected_dir")
                or w2a.get("download_prefs_prompt1") is not True
                or w2a.get("download_prefs_set_prompt0_status") != 0
                or w2a.get("download_prefs_dir_after_nil") != w2a.get("download_prefs_expected_dir")
                or w2a.get("download_prefs_prompt0") is not False
                or w2a.get("download_prefs_reset_status") != 0
                or w2a.get("download_prefs_get_reset_status") != 0
                or w2a.get("download_prefs_dir_after_reset") != w2a.get("download_prefs_default_dir")
                or w2a.get("download_prefs_dir_after_reset") == w2a.get("download_prefs_expected_dir")
                or w2a.get("download_prefs_prompt_after_reset") is not False
                or w2a.get("download_prefs_reisolate_status") != 0
                or w2a.get("download_prefs_reisolate_dir") != w2a.get("download_prefs_expected_dir")):
            raise ContractFailure(f"Wave 2A download prefs probe failed: {w2a}")
        if (w2a.get("clipboard_perm_set_status") != 0
                or w2a.get("clipboard_perm_get_status") != 0
                or w2a.get("clipboard_perm_setting") != 1
                or w2a.get("auto_dl_perm_set_status") != 0
                or w2a.get("auto_dl_perm_get_status") != 0
                or w2a.get("auto_dl_perm_setting") != 2):
            raise ContractFailure(f"Wave 2A expanded permissions probe failed: {w2a}")
        if (w2a.get("auth_challenge_realm") != "RiArc Smoke"
                or w2a.get("auth_challenge_scheme") != "basic"
                or w2a.get("auth_challenge_is_proxy") is not False
                or w2a.get("auth_respond_accept_status") != 0
                or w2a.get("auth_page_text") != "auth-ok"
                or w2a.get("auth_cancel_seen") is not True
                or w2a.get("auth_respond_cancel_status") != 0):
            raise ContractFailure(f"Wave 2A HTTP auth probe failed: {w2a}")
        dlg_res = w2a.get("js_dialog_eval_result") or {}
        if (w2a.get("need_beforeunload_status") != 0
                or w2a.get("need_beforeunload_value") is not True
                or w2a.get("js_alert_seen") is not True
                or w2a.get("js_confirm_seen") is not True
                or w2a.get("js_prompt_seen") is not True
                or dlg_res.get("c") is not True
                or dlg_res.get("p") != "wave2a-answer"
                or w2a.get("beforeunload_stay_seen") is not True
                or w2a.get("beforeunload_leave_seen") is not True):
            raise ContractFailure(f"Wave 2A JS dialog / beforeunload probe failed: {w2a}")
        if (w2a.get("save_page_status") != 0
                or w2a.get("save_page_file_ok") is not True):
            raise ContractFailure(f"Wave 2A save page probe failed: {w2a}")
        if (w2a.get("image_menu_flags_ok") is not True
                or w2a.get("copy_image_status") != 0
                or w2a.get("copy_image_pasteboard_ok") is not True
                or w2a.get("link_menu_flags_ok") is not True
                or w2a.get("save_link_status") != 0
                or w2a.get("save_link_download_seen") is not True
                or not _is_path_within(str(w2a.get("save_link_target_path") or ""),
                                       str(w2a.get("download_prefs_expected_dir") or ""))
                or w2a.get("subframe_setup_ok") is not True
                or w2a.get("subframe_menu_is_subframe") is not True
                or w2a.get("subframe_menu_can_view_source") is not True
                or "/popup" not in str(w2a.get("subframe_menu_frame_url") or "")
                or w2a.get("reload_frame_status") != 0
                or w2a.get("reload_frame_main_token") != "alive"
                or w2a.get("reload_frame_sub_token") is not None
                or w2a.get("view_page_source_ok") is not True
                or w2a.get("view_source_guard_flag_clear") is not True
                or w2a.get("view_source_guard_status") != 4
                or w2a.get("view_source_guard_nested_tab") != 0):
            raise ContractFailure(f"Wave 2A context menu probe failed: {w2a}")
        if (w2a.get("pip_query_status") != 0
                or w2a.get("pip_initial_state") is not False
                or w2a.get("pip_exit_status") != 0
                or w2a.get("color_chooser_cap_set") is not False
                or w2a.get("color_chooser_respond_status") != 6
                or w2a.get("unexpected_nswindow_count") != 0):
            raise ContractFailure(f"Wave 2A PiP / color chooser / window check failed: {w2a}")
        wave2a_verified = True
    isolated_download_dir = (
        str(expected_download_dir)
        if expected_download_dir is not None
        else (str(w2a.get("download_prefs_expected_dir") or "") if isinstance(w2a, dict) else "")
    )
    if isolated_download_dir:
        for event, kind in zip(events, kinds):
            if kind != "download_updated":
                continue
            dl = _field(event, "download")
            if not isinstance(dl, dict):
                continue
            target_path = str(dl.get("target_path") or "")
            if target_path and not _is_path_within(target_path, isolated_download_dir):
                raise ContractFailure(
                    f"Smoke download escaped isolated temp directory {isolated_download_dir!r}: "
                    f"{target_path!r}"
                )
    wave2b_verified = False
    w2b = v2_val.get("wave2b") if isinstance(v2_val, dict) else None
    if isinstance(w2b, dict):
        if (w2b.get("timed_out") is True
                or w2b.get("create_tab_status") != 0
                or w2b.get("invalid_password_respond_status") != 2
                or w2b.get("invalid_autofill_respond_status") != 2
                or w2b.get("unexpected_nswindow_count") != 0):
            raise ContractFailure(f"Wave 2B common probe or window check failed: {w2b}")
        if storage_phase == "write":
            if (w2b.get("save_kind") != 0
                    or w2b.get("save_username") != "riarc_user"
                    or w2b.get("save_has_plaintext_password") is not False
                    or w2b.get("save_password_length") != len("wave2b_secret")
                    or w2b.get("save_can_never_save") is not True
                    or w2b.get("save_respond_status") != 0
                    or w2b.get("save_stale_respond_status") != 2
                    or w2b.get("cancel_prompt_seen") is not True
                    or w2b.get("cancel_prompt_username") != "pending_user"
                    or w2b.get("cancel_event_seen") is not True
                    or w2b.get("cancel_event_code") != 7):
                raise ContractFailure(f"Wave 2B password save/cancel probe failed: {w2b}")
        elif storage_phase == "verify":
            if (w2b.get("update_kind") != 1
                    or w2b.get("update_username") != "riarc_user"
                    or w2b.get("update_has_plaintext_password") is not False
                    or w2b.get("update_password_length") != len("wave2b_updated")
                    or w2b.get("update_can_never_save") is not False
                    or w2b.get("update_never_status") != 1
                    or w2b.get("update_dismiss_status") != 0):
                raise ContractFailure(f"Wave 2B password update restart probe failed: {w2b}")
        wave2b_verified = True
    isolation_events = [e for e, kind in zip(events, kinds) if kind == "profile_isolation"]
    if len(isolation_events) != 1 or _field(isolation_events[0], "passed") is not True:
        raise ContractFailure("same-origin Profile storage isolation did not pass exactly once")
    secondary_tab_value = _field(isolation_events[0], "secondary_tab")
    if secondary_tab_value is None or str(_field(isolation_events[0], "primary_tab")) != primary_tab:
        raise ContractFailure("Profile isolation event did not identify the attached primary and secondary tabs")
    secondary_tab = str(secondary_tab_value)
    if secondary_tab == primary_tab:
        raise ContractFailure("Profile isolation used the same tab for both Profiles")
    if storage_phase == "verify":
        persistence = [e for e, k in zip(events, kinds) if k == "profile_persistence"]
        if (len(persistence) != 1 or _field(persistence[0], "passed") is not True
                or str(_field(persistence[0], "primary_tab")) != primary_tab
                or str(_field(persistence[0], "secondary_tab")) != secondary_tab):
            raise ContractFailure("two Profile stores did not survive a clean process restart")
    all_script_events = [e for e, kind in zip(events, kinds)
                         if kind in {"script_result", "javascript_result"}]
    isolation_requests = {str(_field(e, "request_id")): str(_field(e, "tab"))
                          for e in all_script_events
                          if str(_field(e, "request_id")) in {"10", "11", "12", "13"}}
    expected_request_tabs = {"10": primary_tab, "11": secondary_tab,
                             "12": secondary_tab, "13": primary_tab}
    if any(isolation_requests.get(request_id) != tab
           for request_id, tab in expected_request_tabs.items()):
        raise ContractFailure("Profile isolation JavaScript probes did not round-trip on the expected tabs")
    script_by_request = {str(_field(e, "request_id")): e for e in all_script_events}
    if (_script_value(script_by_request["10"]) is not True
            or _script_value(script_by_request["12"]) is not True
            or not _profile_value(script_by_request["11"], "work" if storage_phase == "verify" else None)
            or not _profile_value(script_by_request["13"], "personal")):
        raise ContractFailure("raw JavaScript values do not prove same-origin Profile isolation")
    if not any(str(_field(e, "tab")) == secondary_tab
               and str(_field(e, "url") or "").startswith(expected_url)
               for e, kind in zip(events, kinds)
               if kind in {"navigation_finished", "load_finished", "did_finish_navigation"}):
        raise ContractFailure("secondary Profile did not load the same-origin fixture")
    if storage_phase == "verify":
        persistence_requests = {str(_field(e, "request_id")): str(_field(e, "tab"))
                                for e in all_script_events
                                if str(_field(e, "request_id")) in {"20", "21"}}
        if persistence_requests != {"20": primary_tab, "21": secondary_tab}:
            raise ContractFailure("persistent storage probes did not use the two expected tabs")
        if (not _profile_value(script_by_request["20"], "personal")
                or not _profile_value(script_by_request["21"], "work")):
            raise ContractFailure("raw JavaScript values do not prove Profile persistence")
        if max(events.index(script_by_request[request]) for request in ("20", "21")) >= min(
                events.index(script_by_request[request]) for request in ("10", "12")):
            raise ContractFailure("Profile persistence was checked after storage was overwritten")
    reopens = [e for e, k in zip(events, kinds) if k == "app_reopen_requested"]
    url_requests = [e for e, k in zip(events, kinds) if k == "open_url_requested"]
    if not reopens or not any(str(_field(e, "url") or "") ==
                             expected_url.removesuffix("/start") + "/host-request"
                             for e in url_requests):
        raise ContractFailure("native client did not receive Dock reopen and external URL requests")
    for event in reopens + url_requests:
        if str(_field(event, "profile")) != "0" or str(_field(event, "tab")) != "0":
            raise ContractFailure("application requests leaked a Chromium-selected Profile or tab")
    for event in attached:
        frame = _field(event, "frame")
        is_nsview = _field(event, "is_nsview") is True
        if is_nsview and _field(event, "is_hidden") is False and isinstance(frame, dict):
            try:
                if float(frame.get("width", 0)) > 0 and float(frame.get("height", 0)) > 0:
                    break
            except (TypeError, ValueError):
                pass
    else:
        raise ContractFailure("native attachment must report a visible NSView with a nonzero frame")

    primary_finished_events = [e for e, kind in zip(events, kinds)
                               if kind in {"navigation_finished", "load_finished", "did_finish_navigation"}
                               and str(_field(e, "tab")) == primary_tab]
    finished = [str(_field(e, "url") or "") for e in primary_finished_events]
    required_paths = ["/start", "/next", "/start", "/next"]
    cursor = 0
    for url in finished:
        if cursor < len(required_paths) and required_paths[cursor] in url:
            cursor += 1
    if cursor != len(required_paths):
        raise ContractFailure(f"navigation/history sequence incomplete; expected {required_paths}, observed {finished}")
    if not finished or not finished[0].startswith(expected_url):
        raise ContractFailure("first finished navigation did not load the supplied localhost fixture")

    # Navigation commands succeeding does not prove that native controls receive
    # the controller state. Require settled snapshots for each history position.
    expected_states = [("/start", 0), ("/next", 1), ("/start", 2), ("/next", 1)]
    state_cursor = 0
    loading_seen = False
    last_nav_flags: int | None = None
    for event, kind in zip(events, kinds):
        if kind != "navigation_state_changed" or str(_field(event, "tab")) != primary_tab:
            continue
        flags = _field(event, "code")
        if not isinstance(flags, int) or flags < 0 or flags & ~7:
            raise ContractFailure("navigation state callback reported invalid flags")
        if (capabilities & (1 << 28)) and last_nav_flags == flags:
            raise ContractFailure(
                f"navigation state callbacks emitted consecutive duplicate flags: {flags}"
            )
        last_nav_flags = flags
        loading_seen |= bool(flags & 4)
        if state_cursor < len(expected_states):
            path, expected_flags = expected_states[state_cursor]
            if urlparse(str(_field(event, "url") or "")).path == path and flags == expected_flags:
                state_cursor += 1
    if state_cursor != len(expected_states) or not loading_seen:
        raise ContractFailure("navigation state callbacks did not report loading and the start/next/back/forward history states")
    if capabilities & (1 << 28):
        nav_state_dedup_verified = True

    title_events = [e for e, kind in zip(events, kinds)
                    if kind in {"title_changed", "title", "document_title_changed"}]
    primary_titles = {str(_field(e, "title") or "") for e in title_events
                      if str(_field(e, "tab")) == primary_tab}
    missing_primary_titles = REQUIRED_TITLES - {"Riarc Fixture Popup"} - primary_titles
    if missing_primary_titles:
        raise ContractFailure(f"missing primary-tab title callbacks: {sorted(missing_primary_titles)}")

    popup_events = [e for e, kind in zip(events, kinds)
                    if kind in {"popup_created", "popup_opened"}
                    and str(_field(e, "tab")) == primary_tab]
    if not popup_events:
        raise ContractFailure("no native popup creation callback from the primary tab was reported")
    popup_tabs = {str(_field(e, "related_tab")) for e in popup_events
                  if _field(e, "related_tab") is not None}
    if not popup_tabs:
        raise ContractFailure("popup creation callback omitted its child tab handle")
    popup_finished = [str(_field(e, "url") or "") for e, kind in zip(events, kinds)
                      if kind in {"navigation_finished", "load_finished", "did_finish_navigation"}
                      and str(_field(e, "tab")) in popup_tabs]
    popup_titles = {str(_field(e, "title") or "") for e in title_events
                    if str(_field(e, "tab")) in popup_tabs}
    if not any("/popup" in url for url in popup_finished):
        raise ContractFailure(f"popup child tab did not finish loading the fixture popup: {popup_finished}")
    if "Riarc Fixture Popup" not in popup_titles:
        raise ContractFailure("popup child tab did not deliver its document title callback")

    missing_titles = REQUIRED_TITLES - (primary_titles | popup_titles)
    if missing_titles:
        raise ContractFailure(f"missing document title callbacks: {sorted(missing_titles)}")

    script_events = [e for e, kind in zip(events, kinds)
                     if kind in {"script_result", "javascript_result"}
                     and str(_field(e, "tab")) == primary_tab]
    js_results: list[dict[str, Any]] = []
    for event in script_events:
        if str(_field(event, "request_id")) != "1":
            continue
        raw = _field(event, "json")
        if isinstance(raw, str):
            try:
                raw = json.loads(raw)
            except json.JSONDecodeError:
                continue
        if isinstance(raw, dict):
            js_results.append(raw)
    if not any(result.get("title") == "Riarc Contract Next"
               and "/next" in str(result.get("href", ""))
               and result.get("readyState") == "complete" for result in js_results):
        raise ContractFailure("JavaScript evaluation callback did not return the loaded /next document state")

    return {"label": label, "engine_version": version, "chromium_revision": revision,
            "api_version": api_version, "events": len(events), "favicon_verified": favicon_verified,
            "site_clearing_verified": site_clearing_verified,
            "devtools_panels_verified": devtools_panels_verified,
            "devtools_hosting_verified": devtools_hosting_verified,
            "permission_dismiss_verified": permission_dismiss_verified,
            "theme_color_verified": theme_color_verified,
            "omnibar_metadata_verified": omnibar_metadata_verified,
            "page_capture_verified": page_capture_verified,
            "capture_resize_verified": capture_resize_verified,
            "warm_view_pool_verified": warm_view_pool_verified,
            "nav_state_dedup_verified": nav_state_dedup_verified,
            "security_info_verified": security_info_verified,
            "navigation_stack_verified": navigation_stack_verified,
            "dock_menu_verified": dock_menu_verified,
            "window_host_verified": window_host_verified,
            "navigation_lifecycle_verified": navigation_lifecycle_verified,
            "editable_state_verified": editable_state_verified,
            "extensions_verified": extensions_verified,
            "extension_commands_verified": extension_commands_verified,
            "extension_omnibox_verified": extension_omnibox_verified,
            "unlimited_history_verified": unlimited_history_verified,
            "browser_import_verified": browser_import_verified,
            "stability_verified": stability_verified,
            "wave2a_verified": wave2a_verified,
            "wave2b_verified": wave2b_verified,
            "navigation_state_verified": True}


def write_mv3_smoke_extension(dest_dir: Path) -> Path:
    """Create a deterministic unpacked MV3 test extension for headless smoke runs."""
    dest_dir.mkdir(parents=True, exist_ok=True)
    (dest_dir / "icon32.png").write_bytes(FAVICON_PNG)
    manifest = {
        "manifest_version": 3,
        "name": "RiArc MV3 Smoke Extension",
        "short_name": "RiArcMV3",
        "version": "1.2.3",
        "description": "Headless MV3 smoke extension",
        "homepage_url": "https://example.com/riarc-mv3",
        "icons": {"32": "icon32.png"},
        "permissions": ["contextMenus", "tabs", "storage", "webNavigation"],
        "host_permissions": ["http://127.0.0.1/*"],
        "background": {"service_worker": "sw.js"},
        "content_scripts": [
            {
                "matches": ["http://127.0.0.1/*"],
                "js": ["content.js"],
                "run_at": "document_end",
            }
        ],
        "action": {
            "default_title": "RiArc Smoke Action",
            "default_popup": "popup.html",
            "default_icon": {"32": "icon32.png"},
        },
        "options_page": "options.html",
        "omnibox": {"keyword": "rimv3"},
        "commands": {
            "smoke-cmd": {
                "suggested_key": {
                    "default": "Ctrl+Shift+U",
                    "mac": "Command+Shift+U",
                },
                "description": "Run smoke command",
            },
            "smoke-global-cmd": {
                "suggested_key": {
                    "default": "Ctrl+Shift+9",
                    "mac": "Command+Shift+9",
                },
                "description": "Run global smoke command",
                "global": True,
            },
        },
    }
    (dest_dir / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    (dest_dir / "content.js").write_text(
        'document.documentElement.dataset.riarcMv3Content = "injected";\n',
        encoding="utf-8",
    )
    (dest_dir / "options.html").write_text(
        "<!doctype html><html><head><meta charset=utf-8><title>RiArc MV3 Options</title></head>"
        "<body><h1>Options</h1></body></html>\n",
        encoding="utf-8",
    )
    (dest_dir / "popup.html").write_text(
        "<!doctype html><html><head><meta charset=utf-8><title>RiArc MV3 Popup</title>"
        "<style>html,body{margin:0;padding:0;}body{width:320px;height:200px;}</style></head>"
        "<body><div id='status'>ok</div><script src='popup.js'></script></body></html>\n",
        encoding="utf-8",
    )
    (dest_dir / "popup.js").write_text(
        "chrome.tabs.query({active: true, currentWindow: true}, (tabs) => {\n"
        "  document.body.style.width = '420px';\n"
        "  document.body.style.height = '260px';\n"
        "  chrome.runtime.sendMessage({type: 'getTabEvents'}, (ev) => {\n"
        "    const ok = Boolean(\n"
        "      ev && ev.created >= 1 && ev.updated >= 1 && ev.activated >= 1 &&\n"
        "      ev.webNav >= 1 && ev.validWindowId === true &&\n"
        "      tabs.length === 1 && tabs[0].windowId > 0 && typeof tabs[0].audible === 'boolean'\n"
        "    );\n"
        "    const title = ok ? 'TABS_EVENTS_OK' : ('TABS_EVENTS_BAD:' + JSON.stringify({ev, tabsCount: tabs.length}));\n"
        "    chrome.action.setTitle({title}, () => {\n"
        "      chrome.action.setBadgeText({text: 'POP:' + tabs.length});\n"
        "    });\n"
        "  });\n"
        "});\n",
        encoding="utf-8",
    )
    (dest_dir / "sw.js").write_text(
        "const tabEvents = {\n"
        "  created: 0,\n"
        "  updated: 0,\n"
        "  activated: 0,\n"
        "  removed: 0,\n"
        "  webNav: 0,\n"
        "  validWindowId: false,\n"
        "};\n"
        "chrome.tabs.onCreated.addListener((tab) => {\n"
        "  tabEvents.created += 1;\n"
        "  if (tab && typeof tab.windowId === 'number' && tab.windowId > 0) {\n"
        "    tabEvents.validWindowId = true;\n"
        "  }\n"
        "});\n"
        "chrome.tabs.onUpdated.addListener(() => {\n"
        "  tabEvents.updated += 1;\n"
        "});\n"
        "chrome.tabs.onActivated.addListener(() => {\n"
        "  tabEvents.activated += 1;\n"
        "});\n"
        "chrome.tabs.onRemoved.addListener(() => {\n"
        "  tabEvents.removed += 1;\n"
        "});\n"
        "chrome.webNavigation.onCommitted.addListener((details) => {\n"
        "  if (details && details.frameId === 0) {\n"
        "    tabEvents.webNav += 1;\n"
        "  }\n"
        "});\n"
        "chrome.runtime.onMessage.addListener((msg, sender, sendResponse) => {\n"
        "  if (msg && msg.type === 'getTabEvents') {\n"
        "    sendResponse(tabEvents);\n"
        "  }\n"
        "});\n"
        "function initExtension() {\n"
        "  chrome.contextMenus.removeAll(() => {\n"
        "    chrome.contextMenus.create({\n"
        "      id: 'riarc-page-item',\n"
        "      title: 'RiArc Page Item',\n"
        "      contexts: ['page']\n"
        "    }, () => {\n"
        "      chrome.contextMenus.create({\n"
        "        id: 'riarc-action-item',\n"
        "        title: 'RiArc Action Item',\n"
        "        contexts: ['action']\n"
        "      }, () => {\n"
        "        chrome.action.setBadgeBackgroundColor({color: '#123456'});\n"
        "        chrome.action.setBadgeTextColor({color: '#FFFFFF'});\n"
        "        chrome.action.setBadgeText({text: '42'});\n"
        "      });\n"
        "    });\n"
        "  });\n"
        "}\n"
        "chrome.runtime.onInstalled.addListener(initExtension);\n"
        "chrome.contextMenus.onClicked.addListener((info) => {\n"
        "  chrome.action.setBadgeText({text: 'MENU:' + info.menuItemId});\n"
        "});\n"
        "chrome.commands.onCommand.addListener((command) => {\n"
        "  if (command === 'smoke-cmd') {\n"
        "    chrome.action.setBadgeText({text: 'CMD'});\n"
        "  } else if (command === 'smoke-global-cmd') {\n"
        "    chrome.action.setBadgeText({text: 'GCMD'});\n"
        "  }\n"
        "});\n"
        "chrome.omnibox.onInputEntered.addListener((text) => {\n"
        "  chrome.action.setBadgeText({text: 'OMNI:' + text});\n"
        "});\n",
        encoding="utf-8",
    )
    return dest_dir


def run_launch(executable: Path, client: Path, label: str, fixture: ContractFixture,
            user_data_dir: Path, storage_phase: str,
            expected_version: str | None = None,
            expected_revision: str | None = None,
            mv3_extension_dir: Path | None = None) -> tuple[dict[str, Any], dict[str, Any]]:
    if not executable.exists():
        raise ContractFailure(f"sample executable does not exist: {executable}")
    if not os.access(executable, os.X_OK):
        raise ContractFailure(f"sample is not executable: {executable}")
    with tempfile.TemporaryDirectory(prefix="riarc-contract-") as temp_dir:
        report_path = Path(temp_dir) / "report.json"
        log_path = Path(temp_dir) / "sample.log"
        start_url = f"{fixture.base_url}/start"
        command = [str(executable), f"--riarc-client={client}",
                   f"--riarc-test-url={start_url}", f"--riarc-test-report={report_path}",
                   f"--riarc-test-storage-phase={storage_phase}",
                   f"--user-data-dir={user_data_dir}", "--no-startup-window",
                   "--no-first-run", "--disable-default-apps", "--use-mock-keychain",
                   "--enable-logging=stderr"]
        if mv3_extension_dir is not None:
            command.append(f"--riarc-test-mv3-extension={mv3_extension_dir}")
        env = os.environ.copy()
        env["RIARC_TEST_PASTEBOARD_NAME"] = f"com.riarc.smoke.{uuid.uuid4().hex}"
        download_dir = Path(temp_dir) / "wave2a-downloads"
        download_dir.mkdir(parents=True, exist_ok=True)
        command.append(f"--riarc-test-download-dir={download_dir}")
        try:
            log_file = log_path.open("w", encoding="utf-8")
            process = subprocess.Popen(command, stdout=log_file, stderr=subprocess.STDOUT,
                                       text=True, start_new_session=True, env=env)
        except OSError as exc:
            if "log_file" in locals():
                log_file.close()
            raise ContractFailure(f"could not launch {executable}: {exc}") from exc
        try:
            deadline = time.monotonic() + TIMEOUT_SECONDS
            success = False
            while time.monotonic() < deadline:
                if report_path.exists():
                    # Atomic report writes let us parse the completed JSON directly.
                    try:
                        report = json.loads(report_path.read_text(encoding="utf-8"))
                    except (OSError, json.JSONDecodeError):
                        time.sleep(0.1)
                        continue
                    if not isinstance(report, dict):
                        raise ContractFailure("report JSON root must be an object")
                    if report.get("schema_version") != 1:
                        raise ContractFailure("sample wrote an unsupported or malformed report schema")
                    lifecycle = report.get("lifecycle")
                    if not isinstance(lifecycle, dict) or lifecycle.get("client_stop_complete") is not True:
                        if process.poll() is not None:
                            log_file.flush()
                            raise ContractFailure(
                                f"sample exited {process.returncode} without completing native client stop: "
                                f"{log_path.read_text(errors='replace')[-4000:]}")
                        time.sleep(0.1)
                        continue
                    summary = verify_report(report, label, start_url,
                                            expected_version, expected_revision, storage_phase,
                                            expected_download_dir=download_dir)
                    try:
                        process.wait(timeout=GRACEFUL_EXIT_TIMEOUT_SECONDS)
                    except subprocess.TimeoutExpired as exc:
                        raise ContractFailure(
                            f"sample wrote its report but did not exit cleanly within "
                            f"{GRACEFUL_EXIT_TIMEOUT_SECONDS}s") from exc
                    log_file.flush()
                    if process.returncode != 0:
                        raise ContractFailure(
                            f"sample exited {process.returncode} after reporting success: "
                            f"{log_path.read_text(errors='replace')[-4000:]}")
                    group_deadline = time.monotonic() + PROCESS_GROUP_EXIT_TIMEOUT_SECONDS
                    while time.monotonic() < group_deadline and _process_group_exists(process.pid):
                        time.sleep(0.1)
                    if _process_group_exists(process.pid):
                        raise ContractFailure("sample exited but Chromium child processes remain")
                    counts = re.findall(r"RIARC_HOST_BROWSER_COUNT phase=(\w+) count=(\d+)",
                                        log_path.read_text(errors="replace"))
                    if (not {"start", "stop"}.issubset({phase for phase, _ in counts})
                            or any(int(count) != 0 for _, count in counts)):
                        raise ContractFailure(f"standard Chrome windows bypassed the native client, or diagnostics missing: {counts}")
                    success = True
                    return report, summary
                if process.poll() is not None:
                    log_file.flush()
                    raise ContractFailure(f"sample exited {process.returncode} before writing report: {log_path.read_text(errors='replace')[-4000:]}")
                time.sleep(0.1)
            raise ContractFailure(f"sample timed out after {TIMEOUT_SECONDS}s without a complete report")
        finally:
            if not success:
                try:
                    os.killpg(process.pid, signal.SIGTERM)
                except (ProcessLookupError, PermissionError):
                    pass
                cleanup_deadline = time.monotonic() + 3
                while time.monotonic() < cleanup_deadline and _process_group_exists(process.pid):
                    time.sleep(0.1)
                if _process_group_exists(process.pid):
                    try:
                        os.killpg(process.pid, signal.SIGKILL)
                    except (ProcessLookupError, PermissionError):
                        pass
                if process.poll() is None:
                    try:
                        process.wait(timeout=3)
                    except subprocess.TimeoutExpired:
                        pass
            log_file.close()


def _verify_imported_sqlite_state(profile_dir: Path) -> None:
    cookies_db = profile_dir / "Cookies"
    if not cookies_db.exists():
        network_cookies_db = profile_dir / "Network" / "Cookies"
        if network_cookies_db.exists():
            cookies_db = network_cookies_db
    if not cookies_db.exists():
        raise ContractFailure(f"Imported Cookies SQLite DB missing: {cookies_db}")
    with sqlite3.connect(f"file:{cookies_db}?mode=ro", uri=True) as conn:
        rows = {
            name: (host_key, path, is_secure, is_httponly)
            for host_key, name, path, is_secure, is_httponly in conn.execute(
                "SELECT host_key, name, path, is_secure, is_httponly FROM cookies"
            )
        }
    expected_cookies = {
        "riarc_imported_cookie": ("127.0.0.1", "/", 0, 0),
        "riarc_domain_cookie": (".domain-import.example", "/", 1, 1),
        "__Host-riarc_token": ("host-prefix.example", "/", 1, 1),
    }
    for name, expected in expected_cookies.items():
        actual = rows.get(name)
        if actual != expected:
            raise ContractFailure(
                f"Imported cookie {name} scoping mismatch after restart: expected {expected}, got {actual}"
            )
    for rejected in ("__Host-bad_domain", "old_cookie"):
        if rejected in rows:
            raise ContractFailure(f"Rejected cookie {rejected} was persisted: {rows[rejected]}")

    history_db = profile_dir / "History"
    if not history_db.exists():
        raise ContractFailure(f"Imported History SQLite DB missing: {history_db}")
    with sqlite3.connect(f"file:{history_db}?mode=ro", uri=True) as conn:
        history_rows = {}
        for url, typed_count, transition, inc_score in conn.execute(
            "SELECT u.url, u.typed_count, v.transition, v.incremented_omnibox_typed_score "
            "FROM urls u JOIN visits v ON v.url = u.id "
            "WHERE u.url LIKE 'https://riarc-ancient.example/%'"
        ):
            history_rows[url] = (typed_count, transition & 0xFF, inc_score)
    expected_history = {
        "https://riarc-ancient.example/200days": (2, 0, 0),
        "https://riarc-ancient.example/400days": (1, 1, 1),
    }
    for url, expected in expected_history.items():
        actual = history_rows.get(url)
        if actual != expected:
            raise ContractFailure(
                f"Imported history transition mismatch for {url}: expected {expected}, got {actual}"
            )


def run_one(executable: Path, client: Path, label: str, fixture: ContractFixture,
            expected_version: str | None = None,
            expected_revision: str | None = None) -> tuple[dict[str, Any], dict[str, Any]]:
    with tempfile.TemporaryDirectory(prefix="riarc-profile-restart-") as directory:
        user_data_dir = Path(directory) / "profile"
        mv3_extension_dir = write_mv3_smoke_extension(Path(directory) / "mv3-smoke-ext")
        first_report, first = run_launch(executable, client, label, fixture, user_data_dir,
                              "write", expected_version, expected_revision,
                              mv3_extension_dir=mv3_extension_dir)
        disposable_dir = user_data_dir / "Riarc-disposable"
        if first.get("devtools_hosting_verified") and disposable_dir.exists():
            raise ContractFailure(f"closed disposable profile directory was not deleted on disk: {disposable_dir}")
        stability_dir = user_data_dir / "Riarc-stability"
        if first.get("stability_verified") and stability_dir.exists():
            raise ContractFailure(f"closed stability profile directory was not deleted on disk: {stability_dir}")
        report, second = run_launch(executable, client, label, fixture, user_data_dir,
                                    "verify", expected_version, expected_revision,
                                    mv3_extension_dir=mv3_extension_dir)
        if second.get("devtools_hosting_verified") and disposable_dir.exists():
            raise ContractFailure(f"closed disposable profile directory remained on disk after verify: {disposable_dir}")
        if second.get("browser_import_verified"):
            _verify_imported_sqlite_state(user_data_dir / "Riarc-personal")
        if first.get("wave2b_verified") and second.get("wave2b_verified"):
            login_db = user_data_dir / "Riarc-personal" / "Login Data"
            if not login_db.exists():
                raise ContractFailure(f"Password store database missing after restart: {login_db}")
            with sqlite3.connect(str(login_db)) as conn:
                rows = conn.execute(
                    "SELECT origin_url, username_value FROM logins"
                ).fetchall()
            usernames = {u for origin, u in rows if origin.startswith(fixture.base_url)}
            if "riarc_user" not in usernames:
                raise ContractFailure(
                    f"Saved login 'riarc_user' for {fixture.base_url} not found in Login Data: {rows}"
                )
            if "pending_user" in usernames:
                raise ContractFailure(
                    f"Cancelled login 'pending_user' unexpectedly persisted in Login Data: {rows}"
                )
        if second.get("wave2b_verified"):
            second["wave2b_verified"] = bool(first.get("wave2b_verified"))
        for key in ("engine_version", "chromium_revision", "api_version"):
            if first[key] != second[key]:
                raise ContractFailure("engine metadata changed across the Profile restart test")
        second["stability_verified"] = bool(first.get("stability_verified"))
        second["profile_restart_verified"] = True
        second["launches"] = 2
        second["events"] += first["events"]
        return {"write": first_report, "verify": report}, second


def _process_group_exists(pgid: int) -> bool:
    try:
        os.killpg(pgid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--engine", action="append", required=True, metavar="LABEL=PATH",
                        help="Chromium app executable; pass once for smoke or twice for acceptance")
    parser.add_argument("--client", type=Path, required=True, help="same native client dylib used with each engine")
    parser.add_argument("--source-root", action="append", required=True, type=Path,
                        help="frozen source root (cover sdk/include, sdk/macos, samples, and tests)")
    parser.add_argument("--client-source-root", type=Path, required=True,
                        help="client source root audited for forbidden direct Chromium includes")
    parser.add_argument("--expected-version", action="append", default=[], metavar="LABEL=VERSION",
                        help="require an engine to report this version from SDK runtime metadata")
    parser.add_argument("--expected-revision", action="append", default=[], metavar="LABEL=REVISION",
                        help="optionally require an exact Chromium revision from SDK runtime metadata")
    parser.add_argument("--baseline", type=Path,
                        help="first-engine smoke JSON; required for two-engine acceptance")
    parser.add_argument("--output", type=Path, help="write machine-readable aggregate JSON here")
    args = parser.parse_args()
    if len(args.engine) not in (1, 2):
        parser.error("pass one --engine for first-version smoke, or two for full acceptance")
    if len(args.engine) == 2 and not args.baseline:
        parser.error("two-engine acceptance requires --baseline from the first-engine smoke run")
    if not args.client.is_file():
        parser.error(f"client dylib does not exist: {args.client}")
    engines: list[tuple[str, Path]] = []
    for item in args.engine:
        label, sep, path = item.partition("=")
        if not sep or not label or not path:
            parser.error(f"invalid --engine {item!r}; expected LABEL=PATH")
        engines.append((label, Path(path).expanduser().resolve()))
    if len({label for label, _ in engines}) != len(engines):
        parser.error("engine labels must be unique")
    expected_versions = _parse_label_values(parser, args.expected_version, "--expected-version")
    expected_revisions = _parse_label_values(parser, args.expected_revision, "--expected-revision")
    engine_labels = {label for label, _ in engines}
    for mapping, option in ((expected_versions, "--expected-version"),
                            (expected_revisions, "--expected-revision")):
        unknown_labels = set(mapping) - engine_labels
        if unknown_labels:
            parser.error(f"{option} names unknown engine labels: {sorted(unknown_labels)}")
    roots = [path.expanduser().resolve() for path in args.source_root]
    client_source_root = args.client_source_root.expanduser().resolve()
    for root in roots + [client_source_root]:
        if not root.is_dir():
            parser.error(f"source root does not exist: {root}")
    protected_roots = [REPO_ROOT / "sdk/include", REPO_ROOT / "sdk/macos",
                       REPO_ROOT / "tests", client_source_root]
    for protected in protected_roots:
        if not any(protected == root or root in protected.parents for root in roots):
            parser.error(f"--source-root must cover the frozen source directory: {protected}")
    audited_roots = {client_source_root, REPO_ROOT / "sdk/include", REPO_ROOT / "sdk/macos"}
    forbidden = [f"{root}: {violation}" for root in sorted(audited_roots)
                 for violation in chromium_include_violations(root)]
    if forbidden:
        print("FAIL: client source imports Chromium internals:\n" + "\n".join(forbidden), file=sys.stderr)
        return 1
    source_hashes_before = {str(root): source_digest(root) for root in roots}
    client_hash_before = hashlib.sha256(args.client.read_bytes()).hexdigest()

    results: list[dict[str, Any]] = []
    run_reports: dict[str, Any] = {}
    baseline_build = None
    try:
        if args.baseline:
            baseline = json.loads(args.baseline.read_text(encoding="utf-8"))
            if not isinstance(baseline, dict):
                raise ContractFailure("baseline JSON root must be an object")
            baseline_build = verify_baseline(baseline, source_hashes_before, client_hash_before)
        with ContractFixture() as fixture:
            for label, executable in engines:
                current_client_hash = hashlib.sha256(args.client.read_bytes()).hexdigest()
                if current_client_hash != client_hash_before:
                    raise ContractFailure(f"client dylib bytes changed before running {label}")
                current_source_hashes = {str(root): source_digest(root) for root in roots}
                if current_source_hashes != source_hashes_before:
                    raise ContractFailure(f"upper-layer source changed before running {label}")
                reports, summary = run_one(executable, args.client.resolve(), label, fixture,
                                     expected_versions.get(label), expected_revisions.get(label))
                results.append(summary)
                run_reports[label] = reports
                if hashlib.sha256(args.client.read_bytes()).hexdigest() != client_hash_before:
                    raise ContractFailure(f"client dylib changed during {label} run")
                if {str(root): source_digest(root) for root in roots} != source_hashes_before:
                    raise ContractFailure(f"upper-layer source changed during {label} run")
        api_versions = {item["api_version"] for item in results}
        if len(api_versions) != 1:
            raise ContractFailure("builds report different SDK API versions; they do not share one SDK API contract")
        if len(results) == 2:
            revisions = {item["chromium_revision"] for item in results}
            versions = {item["engine_version"] for item in results}
            if len(revisions) != 2 or len(versions) != 2:
                raise ContractFailure("the two runs must report distinct actual Chromium builds")
        if baseline_build and not any(
                item["engine_version"] == baseline_build.get("engine_version")
                and item["chromium_revision"] == baseline_build.get("chromium_revision")
                for item in results):
            raise ContractFailure("acceptance did not rerun the original baseline Chromium build")
        source_hashes_after = {str(root): source_digest(root) for root in roots}
        if source_hashes_after != source_hashes_before:
            raise ContractFailure("upper-layer source changed during the two engine runs")
        if hashlib.sha256(args.client.read_bytes()).hexdigest() != client_hash_before:
            raise ContractFailure("client dylib changed during the two engine runs")
    except (ContractFailure, OSError, json.JSONDecodeError) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1

    status = "smoke-pass" if len(results) == 1 else "pass"
    output = {"status": status, "mode": "smoke" if len(results) == 1 else "acceptance",
              "contract": "riarc.chromium-sdk.v2", "builds": results,
              "upper_source_sha256": source_hashes_before,
              "client_source_sha256": source_digest(client_source_root),
              "client_dylib_sha256": client_hash_before,
              "sdk_internal_source_sha256": source_digest(REPO_ROOT / "sdk/chromium"),
              "run_reports": run_reports,
              "chromium_internal_includes": []}
    if args.baseline:
        output["baseline_report_sha256"] = hashlib.sha256(args.baseline.read_bytes()).hexdigest()
    encoded = json.dumps(output, indent=2, sort_keys=True)
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(encoded + "\n", encoding="utf-8")
    print(encoded)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
