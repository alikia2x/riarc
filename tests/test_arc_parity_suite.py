"""Deterministic unit tests for the 3-tier Arc observation & parity suite.

Covers:
- Declarative scenario registry schema validation (tests/arc_parity/scenarios.json)
- Tier 1 Arc oracle extraction, graceful missing-app degradation, caching, and probe scoring
- Tier 3 TCC preflight, blocked_tcc handling, live_actions validation/execution, burst motion
  metrics, side-by-side PNG contact sheet generation, and isolated temp profile cleanup
- Unified arc_parity_suite.py CLI (doctor, oracle, run, report) and Markdown/JSON reporting

Safety: 100% in-memory/tempdir deterministic tests with zero GUI popups and zero
clipboard or UserDefaults mutations.
"""

from __future__ import annotations

import contextlib
import io
import json
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "scripts"))

import arc_parity_live as live
import arc_parity_oracle as oracle
import arc_parity_probe as probe
import arc_parity_suite as suite

REQUIRED_SCENARIO_IDS = {
    "sidebar_dark_resting",
    "sidebar_light_tinted_resting",
    "folder_icons_closed_open",
    "folder_hover_preview",
    "tab_close_animation",
    "inline_url_bar_glass",
    "command_bar_glass",
    "plus_action_popover",
    "space_icon_picker_56",
    "theme_color_picker",
    "peek_action_rail",
    "space_bar_drag_reorder",
    "trackpad_space_swipe",
    "modal_alert_slide",
}


def _make_rect_rgba(
    width: int,
    height: int,
    bg: tuple[int, int, int, int],
    rect: tuple[int, int, int, int] | None,
    fg: tuple[int, int, int, int],
) -> probe.RGBAImage:
    buf = bytearray(bytes(bg) * (width * height))
    if rect is not None:
        rx, ry, rw, rh = rect
        for y in range(max(0, ry), min(height, ry + rh)):
            for x in range(max(0, rx), min(width, rx + rw)):
                off = (y * width + x) * 4
                buf[off : off + 4] = bytes(fg)
    return probe.RGBAImage(width, height, bytes(buf))


def _create_mock_arc_bundle(root: Path, *, version: str = "1.177.0", build: str = "92859") -> Path:
    app = root / "MockArc.app"
    res_root = app / "Contents" / "Resources"
    (res_root / "ARCUI_ARCUI.bundle" / "Contents" / "Resources").mkdir(parents=True)
    (res_root / "Assets.car").write_bytes(b"mock-root-car")
    (res_root / "ARCUI_ARCUI.bundle" / "Contents" / "Resources" / "Assets.car").write_bytes(
        b"mock-arcui-car"
    )
    fw_dir = app / "Contents" / "Frameworks"
    (fw_dir / "ArcCore.framework").mkdir(parents=True)
    (fw_dir / "Lottie.framework").mkdir(parents=True)
    macos_dir = app / "Contents" / "MacOS"
    macos_dir.mkdir(parents=True)
    (macos_dir / "Arc").write_bytes(b"mock-binary")
    with (app / "Contents" / "Info.plist").open("wb") as handle:
        plistlib.dump(
            {
                "CFBundleIdentifier": "company.thebrowser.Browser",
                "CFBundleShortVersionString": version,
                "CFBundleVersion": build,
                "CFBundleExecutable": "Arc",
                "LSMinimumSystemVersion": "14.0",
            },
            handle,
        )
    return app


def _make_fake_oracle_run_cmd(asset_map: dict[str, list[dict]], nm_out: str, strings_out: str):
    def fake_run(cmd, **kwargs):
        cmd_str = " ".join(str(part) for part in cmd)
        if "assetutil" in cmd_str:
            car_path = str(cmd[-1])
            for suffix, entries in sorted(asset_map.items(), key=lambda kv: -len(kv[0])):
                if car_path.endswith(suffix):
                    return subprocess.CompletedProcess(cmd, 0, json.dumps(entries), "")
            return subprocess.CompletedProcess(cmd, 0, "[]", "")
        exe = Path(cmd[0]).name
        if exe == "otool":
            out = (
                "/Applications/Arc.app/Contents/MacOS/Arc:\n"
                "\t@rpath/ArcCore.framework/ArcCore (compatibility version 1.0.0)\n"
                "\t@rpath/Lottie.framework/Lottie (compatibility version 1.0.0)\n"
            )
            return subprocess.CompletedProcess(cmd, 0, out, "")
        if exe == "nm":
            return subprocess.CompletedProcess(cmd, 0, nm_out, "")
        if exe == "swift-demangle":
            lines = (kwargs.get("input") or "").splitlines()
            return subprocess.CompletedProcess(
                cmd, 0, "\n".join(f"Demangled.{ln}" for ln in lines) + "\n", ""
            )
        if exe == "strings":
            return subprocess.CompletedProcess(cmd, 0, strings_out, "")
        return subprocess.CompletedProcess(cmd, 0, "", "")

    return fake_run


class FakeLiveBridge(live.LiveMacOSBridge):
    """Deterministic in-memory bridge supporting hover/click/drag/hotkey and burst frames."""

    def __init__(
        self,
        *,
        screen_ok: bool = True,
        ax_ok: bool = True,
        arc_windows: list[dict] | None = None,
        riarc_windows: list[dict] | None = None,
        arc_frames: list[probe.RGBAImage] | None = None,
        riarc_frames: list[probe.RGBAImage] | None = None,
    ) -> None:
        super().__init__()
        self.screen_ok = screen_ok
        self.ax_ok = ax_ok
        self.arc_windows = arc_windows if arc_windows is not None else []
        self.riarc_windows = riarc_windows if riarc_windows is not None else []
        self.arc_frames = arc_frames or [
            _make_rect_rgba(120, 80, (20, 22, 28, 255), (10, 10, 30, 20), (220, 225, 235, 255))
        ]
        self.riarc_frames = riarc_frames or [
            _make_rect_rgba(120, 80, (20, 22, 28, 255), (10, 10, 30, 20), (220, 225, 235, 255))
        ]
        self._capture_counts: dict[int, int] = {}
        self.events: list[tuple] = []

    def has_screen_recording_permission(self) -> bool:
        return self.screen_ok

    def has_accessibility_permission(self) -> bool:
        return self.ax_ok

    def discover_app_windows(self, app_name: str, *, include_overlays: bool = False) -> dict:
        wins = self.arc_windows if app_name.lower() == "arc" else self.riarc_windows
        return {
            "query": app_name,
            "global_appearance": "dark",
            "apps": [],
            "windows": list(wins),
        }

    def dump_ax_tree(
        self,
        pid: int,
        window_frame: probe.Rect,
        *,
        region_rect: probe.Rect | None = None,
        max_depth: int = 6,
        max_nodes: int = 250,
    ) -> list[dict]:
        self.require_accessibility()
        self.events.append(("dump_ax_tree", pid))
        return [{"role": "AXWindow", "title": f"pid-{pid}", "children": []}]

    def activate_app(self, pid: int) -> None:
        self.events.append(("activate", pid))

    def capture_window_png(
        self, window_id: int, out_path: Path, *, include_cursor: bool = False
    ) -> None:
        self.require_screen_recording()
        idx = self._capture_counts.get(window_id, 0)
        self._capture_counts[window_id] = idx + 1
        seq = self.arc_frames if window_id == 101 else self.riarc_frames
        img = seq[min(idx, len(seq) - 1)]
        probe.encode_png_rgba(img, out_path)
        self.events.append(("capture", window_id, idx))

    def post_mouse_move(self, x: float, y: float) -> None:
        self.events.append(("move", x, y))

    def post_mouse_click(
        self, x: float, y: float, *, button: str = "left", click_count: int = 1
    ) -> None:
        self.events.append(("click", x, y, button, click_count))

    def post_mouse_drag(
        self,
        from_x: float,
        from_y: float,
        to_x: float,
        to_y: float,
        *,
        duration_ms: int = 240,
        steps: int = 12,
    ) -> None:
        self.events.append(("drag", from_x, from_y, to_x, to_y, duration_ms))

    def post_key(self, key: str, modifiers=()) -> None:
        self.events.append(("key", key, list(modifiers)))


class ScenarioRegistrySchemaTests(unittest.TestCase):
    def test_scenarios_json_has_all_required_scenarios_and_valid_schema(self):
        scenarios = suite.load_and_validate_scenarios(suite.DEFAULT_SCENARIOS_PATH)
        self.assertGreaterEqual(len(scenarios), 14)

        found_ids = {sc["id"] for sc in scenarios}
        missing_ids = REQUIRED_SCENARIO_IDS - found_ids
        self.assertEqual(missing_ids, set(), f"Missing required scenario IDs: {missing_ids}")

        swift_src = suite.DEFAULT_REAL_UI_SWIFT.read_text(encoding="utf-8")
        defined_invariants = set(
            re.findall(r"\bstatic\s+func\s+(testInvariant\w+)\s*\(", swift_src)
        )

        for sc in scenarios:
            for field in suite.REQUIRED_SCENARIO_FIELDS:
                self.assertIn(field, sc)
            self.assertIsInstance(sc["oracle_probes"], dict)
            self.assertIsInstance(sc["live_actions"], list)
            self.assertGreater(len(sc["live_actions"]), 0)
            self.assertIsInstance(sc["invariants"], dict)
            self.assertGreater(len(sc["invariants"]), 0)

            filt = sc["real_ui_test_filter"]
            if filt.startswith("testInvariant"):
                self.assertIn(
                    filt,
                    defined_invariants,
                    f"Scenario '{sc['id']}' filter '{filt}' not found in RealWindowUIInvariantTests.swift",
                )

    def test_live_actions_validation_rejects_bad_actions(self):
        with self.assertRaises(probe.ProbeError):
            live.validate_live_actions([{"action": "fly_to_moon"}])
        with self.assertRaises(probe.ProbeError):
            live.validate_live_actions([{"action": "drag", "from_x": 10, "from_y": 20}])
        with self.assertRaises(probe.ProbeError):
            live.validate_live_actions([{"action": "dwell_ms", "ms": -5}])
        with self.assertRaises(probe.ProbeError):
            live.validate_live_actions([{"action": "capture_motion_fps", "name": "clip", "fps": 0}])


class Tier1OracleTests(unittest.TestCase):
    def test_extract_arc_oracle_parses_bundle_catalogs_symbols_and_caches(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            app = _create_mock_arc_bundle(root, version="1.177.0", build="92859")
            scenarios_path = root / "scenarios.json"
            scenarios_path.write_text(
                json.dumps(
                    {
                        "schema_version": 1,
                        "scenarios": [
                            {
                                "id": "folder_hover_preview",
                                "title": "Folder Hover Preview",
                                "surface": "folder_preview",
                                "real_ui_test_filter": "testInvariant15",
                                "oracle_probes": {
                                    "symbols": ["SidebarPreviewHoverTracker", "PopoverBackgroundView"],
                                    "strings": ["FolderPreviewView"],
                                    "assets": [
                                        {
                                            "catalog": "Assets.car",
                                            "names": ["PreviewBackgroundColor"],
                                        },
                                        {
                                            "catalog": "ARCUI_ARCUI.bundle/Contents/Resources/Assets.car",
                                            "names": ["PopoverBackground"],
                                        },
                                    ],
                                },
                                "live_actions": [{"action": "capture_still", "name": "x"}],
                                "invariants": {"hover_dwell_ms": 200},
                            },
                            {
                                "id": "missing_probe_case",
                                "title": "Missing Probe Case",
                                "surface": "test",
                                "real_ui_test_filter": "testNone",
                                "oracle_probes": {
                                    "symbols": ["NonExistentClassXYZ"],
                                    "strings": ["FolderPreviewView"],
                                    "assets": [],
                                },
                                "live_actions": [{"action": "capture_still", "name": "y"}],
                                "invariants": {},
                            },
                        ],
                    }
                ),
                encoding="utf-8",
            )
            out_json = root / "arc-oracle.json"

            asset_map = {
                "Resources/Assets.car": [
                    {"AssetStorageVersion": "mock"},
                    {
                        "Name": "PreviewBackgroundColor",
                        "AssetType": "Color",
                        "Appearance": "NSAppearanceNameDarkAqua",
                    },
                ],
                "ARCUI_ARCUI.bundle/Contents/Resources/Assets.car": [
                    {"AssetStorageVersion": "mock"},
                    {
                        "Name": "PopoverBackground",
                        "AssetType": "Color",
                        "Appearance": "NSAppearanceNameDarkAqua",
                    },
                ],
            }
            fake_run = _make_fake_oracle_run_cmd(
                asset_map,
                nm_out="_$s3Arc26SidebarPreviewHoverTrackerC\n",
                strings_out=(
                    "FolderIconView\n"
                    "SidebarPreviewHoverTracker\n"
                    "PopoverBackgroundView\n"
                    "FolderPreviewView\n"
                ),
            )

            report = oracle.extract_arc_oracle(
                app_path=app,
                scenarios_path=scenarios_path,
                output_path=out_json,
                use_cache=False,
                run_cmd=fake_run,
            )
            self.assertEqual(report["status"], "ok")
            self.assertFalse(report["from_cache"])
            self.assertEqual(report["arc_bundle"]["version"], "1.177.0")
            self.assertEqual(report["arc_bundle"]["build"], "92859")
            self.assertEqual(report["frameworks"]["bundled"], ["ArcCore.framework", "Lottie.framework"])
            self.assertTrue(out_json.is_file())

            by_id = {v["scenario_id"]: v for v in report["scenario_verifications"]}
            self.assertEqual(by_id["folder_hover_preview"]["status"], "pass")
            self.assertEqual(by_id["folder_hover_preview"]["matched_probes"], 5)
            self.assertEqual(by_id["missing_probe_case"]["status"], "partial")
            self.assertIn("symbol:NonExistentClassXYZ", by_id["missing_probe_case"]["missing"])

            # Subsequent call with use_cache=True reuses cache without invoking subprocesses.
            def fail_if_called(*args, **kwargs):
                raise AssertionError("run_cmd should not be invoked on valid cache hit")

            cached = oracle.extract_arc_oracle(
                app_path=app,
                scenarios_path=scenarios_path,
                output_path=out_json,
                use_cache=True,
                run_cmd=fail_if_called,
            )
            self.assertTrue(cached["from_cache"])
            self.assertEqual(cached["arc_bundle"]["build"], "92859")

            # Mutating Arc Info.plist build invalidates the cache cleanly.
            with (app / "Contents" / "Info.plist").open("wb") as handle:
                plistlib.dump(
                    {
                        "CFBundleIdentifier": "company.thebrowser.Browser",
                        "CFBundleShortVersionString": "1.178.0",
                        "CFBundleVersion": "93000",
                        "CFBundleExecutable": "Arc",
                    },
                    handle,
                )
            refreshed = oracle.extract_arc_oracle(
                app_path=app,
                scenarios_path=scenarios_path,
                output_path=out_json,
                use_cache=True,
                run_cmd=fake_run,
            )
            self.assertFalse(refreshed["from_cache"])
            self.assertEqual(refreshed["arc_bundle"]["build"], "93000")

    def test_extract_arc_oracle_degrades_gracefully_when_arc_missing(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            out_json = root / "arc-oracle.json"
            report = oracle.extract_arc_oracle(
                app_path=root / "DoesNotExist.app",
                scenarios_path=suite.DEFAULT_SCENARIOS_PATH,
                output_path=out_json,
            )
            self.assertEqual(report["status"], "missing_arc_app")
            self.assertFalse(report["summary"]["arc_installed"])
            self.assertTrue(out_json.is_file())
            self.assertTrue(
                all(
                    v["status"] == "skipped_missing_arc"
                    for v in report["scenario_verifications"]
                )
            )
            summary_txt = oracle.format_oracle_summary(report)
            self.assertIn("missing_arc_app", summary_txt)


class Tier3LiveAndTCCTests(unittest.TestCase):
    def test_preflight_tcc_reports_exact_missing_permissions_and_settings_paths(self):
        both_missing = live.preflight_tcc(FakeLiveBridge(screen_ok=False, ax_ok=False))
        self.assertFalse(both_missing.ready)
        self.assertEqual(both_missing.missing_permissions, ["Screen Recording", "Accessibility"])
        self.assertEqual(len(both_missing.remediation), 2)
        self.assertIn("Screen & System Audio Recording", both_missing.remediation[0]["settings_path"])
        self.assertIn("Accessibility", both_missing.remediation[1]["settings_path"])

        only_screen = live.preflight_tcc(FakeLiveBridge(screen_ok=False, ax_ok=True))
        self.assertEqual(only_screen.missing_permissions, ["Screen Recording"])

        only_ax = live.preflight_tcc(FakeLiveBridge(screen_ok=True, ax_ok=False))
        self.assertEqual(only_ax.missing_permissions, ["Accessibility"])

        both_ok = live.preflight_tcc(FakeLiveBridge(screen_ok=True, ax_ok=True))
        self.assertTrue(both_ok.ready)
        self.assertEqual(both_ok.missing_permissions, [])

    def test_run_live_scenario_returns_blocked_tcc_without_touching_windows(self):
        bridge = FakeLiveBridge(screen_ok=False, ax_ok=True)
        scenario = {
            "id": "sidebar_dark_resting",
            "surface": "sidebar",
            "live_actions": [{"action": "capture_still", "name": "resting"}],
            "invariants": {"min_similarity_score": 0.9},
        }
        with tempfile.TemporaryDirectory() as tmpdir:
            result = live.run_live_scenario(
                scenario,
                output_dir=Path(tmpdir),
                bridge=bridge,
                attach_only=True,
            )
            self.assertEqual(result["status"], "blocked_tcc")
            self.assertEqual(result["tcc"]["missing_permissions"], ["Screen Recording"])
            self.assertEqual(bridge.events, [])
            self.assertIsNone(result["side_by_side_png"])

    def test_run_live_scenario_executes_actions_burst_motion_and_builds_side_by_side_png(self):
        arc_win = [
            {
                "window_id": 101,
                "owner_name": "Arc",
                "pid": 1111,
                "bundle_id": "company.thebrowser.Browser",
                "title": "Arc",
                "layer": 0,
                "frame": {"x": 50, "y": 40, "width": 120, "height": 80},
                "backing_scale": 1.0,
                "is_onscreen": True,
                "appearance": "dark",
            }
        ]
        riarc_win = [
            {
                "window_id": 202,
                "owner_name": "RiArc",
                "pid": 2222,
                "bundle_id": "com.riarc.browser",
                "title": "RiArc",
                "layer": 0,
                "frame": {"x": 250, "y": 40, "width": 120, "height": 80},
                "backing_scale": 1.0,
                "is_onscreen": True,
                "appearance": "dark",
            }
        ]
        bg = (15, 18, 24, 255)
        motion_frames = [
            _make_rect_rgba(120, 80, bg, None, bg),
            _make_rect_rgba(120, 80, bg, (20, 10, 24, 16), (180, 190, 210, 255)),
            _make_rect_rgba(120, 80, bg, (20, 22, 24, 16), (220, 230, 245, 255)),
            _make_rect_rgba(120, 80, bg, (20, 28, 24, 16), (220, 230, 245, 255)),
            _make_rect_rgba(120, 80, bg, (20, 28, 24, 16), (220, 230, 245, 255)),
        ]
        bridge = FakeLiveBridge(
            screen_ok=True,
            ax_ok=True,
            arc_windows=arc_win,
            riarc_windows=riarc_win,
            arc_frames=motion_frames,
            riarc_frames=motion_frames,
        )
        scenario = {
            "id": "folder_hover_preview",
            "surface": "folder_preview",
            "live_actions": [
                {"action": "hover", "x": 10, "y": 20},
                {"action": "dwell_ms", "ms": 10},
                {"action": "drag", "from_x": 10, "from_y": 20, "to_x": 40, "to_y": 20, "duration_ms": 50},
                {"action": "right_click", "x": 15, "y": 25},
                {"action": "hotkey", "key": "escape", "modifiers": []},
                {
                    "action": "capture_motion_fps",
                    "name": "popout",
                    "fps": 60,
                    "duration_ms": 80,
                    "crop": "0,0,120,80",
                    "trigger": {"action": "click", "x": 12, "y": 14},
                },
                {"action": "capture_still", "name": "settled", "crop": "0,0,120,80"},
            ],
            "invariants": {
                "min_similarity_score": 0.99,
                "max_scale_overshoot": 0.05,
            },
        }
        with tempfile.TemporaryDirectory() as tmpdir:
            out_dir = Path(tmpdir)
            res = live.run_live_scenario(
                scenario,
                output_dir=out_dir,
                bridge=bridge,
                attach_only=True,
                prefer_video_capture=False,
                renderer="python",
                sleep_fn=lambda _s: None,
            )
            self.assertEqual(res["status"], "pass")
            self.assertTrue(res["invariants"]["passed"])
            self.assertIsNotNone(res["side_by_side_png"])
            sheet_path = Path(res["side_by_side_png"])
            self.assertTrue(sheet_path.is_file())
            self.assertEqual(sheet_path, out_dir / "frames" / "folder_hover_preview.png")
            self.assertEqual(res["comparison"]["similarity_score"], 1.0)
            self.assertGreater(res["riarc_motion"]["duration_ms"], 0.0)
            self.assertIn(("drag", 60.0, 60.0, 90.0, 60.0, 50), bridge.events)
            self.assertIn(("click", 65.0, 65.0, "right", 1), bridge.events)
            self.assertIn(("key", "escape", []), bridge.events)

    def test_isolated_riarc_session_cleans_up_temp_profile_on_exception(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            mock_app = Path(tmpdir) / "Riarc.app"
            exe = mock_app / "Contents" / "MacOS" / "RiArc"
            exe.parent.mkdir(parents=True)
            exe.write_bytes(b"mock")

            class FakeProc:
                def __init__(self, pid: int = 7777) -> None:
                    self.pid = pid
                    self.returncode = None
                    self.terminated = False

                def poll(self):
                    return self.returncode

                def terminate(self):
                    self.terminated = True
                    self.returncode = 0

                def wait(self, timeout=None):
                    return 0

                def kill(self):
                    self.returncode = -9

            spawned: dict[str, object] = {}

            def fake_popen(cmd, **kwargs):
                proc = FakeProc()
                spawned["cmd"] = cmd
                spawned["proc"] = proc
                return proc

            bridge = FakeLiveBridge(
                screen_ok=True,
                ax_ok=True,
                riarc_windows=[
                    {
                        "window_id": 303,
                        "owner_name": "RiArc",
                        "pid": 7777,
                        "bundle_id": "com.riarc.browser",
                        "title": "RiArc",
                        "layer": 0,
                        "frame": {"x": 0, "y": 0, "width": 800, "height": 600},
                        "backing_scale": 2.0,
                        "is_onscreen": True,
                        "appearance": "dark",
                    }
                ],
            )

            created_profile: Path | None = None
            with self.assertRaises(RuntimeError):
                with live.IsolatedRiArcSession(
                    mock_app,
                    bridge=bridge,
                    launch_timeout_s=2.0,
                    poll_interval_s=0.01,
                    popen_factory=fake_popen,
                ) as session:
                    created_profile = session.user_data_dir
                    self.assertIsNotNone(created_profile)
                    self.assertTrue(created_profile.is_dir())
                    self.assertTrue(
                        any(str(created_profile) in arg for arg in spawned["cmd"])
                    )
                    raise RuntimeError("boom")

            self.assertIsNotNone(created_profile)
            self.assertFalse(created_profile.exists())
            self.assertTrue(spawned["proc"].terminated)


class UnifiedSuiteAndReportTests(unittest.TestCase):
    def test_doctor_and_open_tcc_settings_helper(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            mock_arc = _create_mock_arc_bundle(root)
            mock_riarc = root / "Riarc.app"
            mock_riarc.mkdir()
            mock_tests = root / "riarc-layout-tests"
            mock_tests.write_bytes(b"mock")

            opened: list[list[str]] = []

            def fake_run(cmd, **kwargs):
                exe = Path(cmd[0]).name
                if exe == "riarc-layout-tests":
                    return subprocess.CompletedProcess(
                        cmd, 0, "LayoutTests\nreal-ui-invariants\n", ""
                    )
                if exe == "codesign":
                    return subprocess.CompletedProcess(
                        cmd,
                        0,
                        "",
                        "Identifier=com.riarc.browser\nAuthority=Apple Development: Test\nTeamIdentifier=ABC123\n",
                    )
                if exe == "open":
                    opened.append(list(cmd))
                    return subprocess.CompletedProcess(cmd, 0, "", "")
                return subprocess.CompletedProcess(cmd, 0, "", "")

            bridge = FakeLiveBridge(screen_ok=False, ax_ok=True)
            doc = suite.run_doctor(
                arc_app=mock_arc,
                riarc_app=mock_riarc,
                layout_tests_bin=mock_tests,
                scenarios_path=suite.DEFAULT_SCENARIOS_PATH,
                open_tcc_settings_flag=True,
                bridge=bridge,
                run_cmd=fake_run,
            )
            self.assertEqual(doc["tier1_oracle"]["status"], "ready")
            self.assertEqual(doc["tier2_real_ui"]["status"], "ready")
            self.assertEqual(doc["tier3_live"]["status"], "blocked_tcc")
            self.assertEqual(doc["tier3_live"]["tcc"]["missing_permissions"], ["Screen Recording"])
            self.assertEqual(len(opened), 1)
            self.assertIn("Privacy_ScreenCapture", opened[0][1])

            table = suite.format_doctor_table(doc)
            self.assertIn("RiArc 3-Tier Arc Parity Framework Doctor", table)
            self.assertIn("blocked_tcc", table)
            self.assertIn("Screen Recording: MISSING", table)

    def test_suite_run_writes_report_json_and_summary_md_and_handles_tcc_block(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            mock_arc = _create_mock_arc_bundle(root)
            mock_tests = root / "riarc-layout-tests"
            mock_tests.write_bytes(b"mock")
            out_dir = root / "parity-report"

            asset_map = {
                "Resources/Assets.car": [
                    {"AssetStorageVersion": "mock"},
                    {"Name": "SidebarBorderColor", "AssetType": "Color"},
                    {"Name": "CellDropShadow", "AssetType": "Image"},
                ]
            }
            oracle_fake = _make_fake_oracle_run_cmd(
                asset_map,
                nm_out="TablistOutlineView\nSidebarResizeRegionView\n",
                strings_out="TablistOutlineView\nSidebarResizeRegionView\nSidebarBorderColor\n",
            )

            def combined_run(cmd, **kwargs):
                if Path(cmd[0]).name == "riarc-layout-tests":
                    if "--list" in cmd:
                        return subprocess.CompletedProcess(
                            cmd, 0, "LayoutTests\nreal-ui-invariants\n", ""
                        )
                    return subprocess.CompletedProcess(cmd, 0, "PASS real-ui-invariants\n", "")
                return oracle_fake(cmd, **kwargs)

            # Live mode with missing TCC -> exit code 2, explicit blocked_tcc in report & summary.
            blocked_bridge = FakeLiveBridge(screen_ok=False, ax_ok=False)
            stdout = io.StringIO()
            with contextlib.redirect_stdout(stdout):
                rc = suite.main(
                    [
                        "run",
                        "--scenario",
                        "sidebar_dark_resting",
                        "--live",
                        "--output-dir",
                        str(out_dir),
                        "--arc-app",
                        str(mock_arc),
                        "--layout-tests-bin",
                        str(mock_tests),
                    ],
                    bridge=blocked_bridge,
                    run_cmd=combined_run,
                )
            self.assertEqual(rc, 2)
            report_path = out_dir / "report.json"
            summary_path = out_dir / "summary.md"
            self.assertTrue(report_path.is_file())
            self.assertTrue(summary_path.is_file())

            report = json.loads(report_path.read_text(encoding="utf-8"))
            self.assertEqual(report["summary"]["tier1_status"], "pass")
            self.assertEqual(report["summary"]["tier2_status"], "pass")
            self.assertEqual(report["summary"]["tier3_status"], "blocked_tcc")
            self.assertEqual(len(report["scenarios"]), 1)
            self.assertEqual(report["scenarios"][0]["id"], "sidebar_dark_resting")
            self.assertEqual(report["scenarios"][0]["tier3"]["status"], "blocked_tcc")

            summary_md = summary_path.read_text(encoding="utf-8")
            self.assertIn("Tier 3 Blocked by macOS TCC Permissions", summary_md)
            self.assertIn("sidebar_dark_resting", summary_md)

            # Verify 'report' subcommand renders existing report.json cleanly.
            rep_stdout = io.StringIO()
            with contextlib.redirect_stdout(rep_stdout):
                rep_rc = suite.main(["report", "--input", str(report_path)])
            self.assertEqual(rep_rc, 0)
            self.assertIn("# RiArc 3-Tier Arc Parity Report", rep_stdout.getvalue())


if __name__ == "__main__":
    unittest.main()
