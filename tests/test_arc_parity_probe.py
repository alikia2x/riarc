"""Deterministic unit tests for scripts/arc_parity_probe.py."""

from __future__ import annotations

import contextlib
import io
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "scripts"))
import arc_parity_probe as probe


def make_solid_rgba(
    width: int, height: int, color: tuple[int, int, int, int]
) -> probe.RGBAImage:
    return probe.RGBAImage(width, height, bytes(color) * (width * height))


def make_rect_frame(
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


class FakeBridge(probe.MacOSBridge):
    """Deterministic in-memory macOS bridge for unit tests."""

    def __init__(
        self,
        *,
        screen_ok: bool = True,
        ax_ok: bool = True,
        windows: list[dict] | None = None,
        ax_tree: list[dict] | None = None,
    ) -> None:
        super().__init__()
        self.screen_ok = screen_ok
        self.ax_ok = ax_ok
        self.windows = windows if windows is not None else []
        self.ax_tree = ax_tree if ax_tree is not None else []
        self.events: list[tuple] = []

    def has_screen_recording_permission(self) -> bool:
        return self.screen_ok

    def has_accessibility_permission(self) -> bool:
        return self.ax_ok

    def discover_app_windows(self, app_name: str, *, include_overlays: bool = False) -> dict:
        return {
            "query": app_name,
            "global_appearance": "dark",
            "apps": [],
            "windows": list(self.windows),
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
        self.events.append(("dump_ax_tree", pid, region_rect))
        return list(self.ax_tree)

    def activate_app(self, pid: int) -> None:
        self.events.append(("activate", pid))

    def capture_window_png(
        self, window_id: int, out_path: Path, *, include_cursor: bool = False
    ) -> None:
        self.require_screen_recording()
        self.events.append(("capture_window_png", window_id, include_cursor))
        img = make_rect_frame(200, 120, (20, 24, 32, 255), (20, 20, 80, 40), (240, 240, 255, 255))
        probe.encode_png_rgba(img, out_path)

    def post_mouse_move(self, x: float, y: float) -> None:
        self.events.append(("move", x, y))

    def post_mouse_click(
        self, x: float, y: float, *, button: str = "left", click_count: int = 1
    ) -> None:
        self.events.append(("click", x, y, button, click_count))

    def post_scroll(
        self, x: float, y: float, dx: int, dy: int, *, units: str = "pixel"
    ) -> None:
        self.events.append(("scroll", x, y, dx, dy, units))

    def post_key(self, key: str, modifiers=()) -> None:
        self.events.append(("key", key, list(modifiers)))


class CLParsingAndStepValidationTests(unittest.TestCase):
    def test_parses_all_subcommands_cleanly(self):
        parser = probe.build_parser()

        args_inspect = parser.parse_args(
            ["inspect-app", "--app", "Arc", "--region", "sidebar", "--max-depth", "4"]
        )
        self.assertEqual(args_inspect.command, "inspect-app")
        self.assertEqual(args_inspect.app, "Arc")
        self.assertEqual(args_inspect.region, "sidebar")
        self.assertEqual(args_inspect.max_depth, 4)

        args_capture = parser.parse_args(
            ["capture-window", "--app", "RiArc", "--out", "/tmp/out.png", "--crop", "0,0,260,800"]
        )
        self.assertEqual(args_capture.command, "capture-window")
        self.assertEqual(args_capture.crop, "0,0,260,800")
        self.assertEqual(args_capture.coords, "points")

        args_interact = parser.parse_args(
            ["interact-and-capture", "--app", "Arc", "--steps", "[]", "--out-dir", "/tmp/run"]
        )
        self.assertEqual(args_interact.command, "interact-and-capture")

        args_motion = parser.parse_args(
            [
                "analyze-motion",
                "--video",
                "/tmp/clip.mov",
                "--roi",
                "10,20,100,80",
                "--out-dir",
                "/tmp/motion",
                "--format",
                "json",
            ]
        )
        self.assertEqual(args_motion.command, "analyze-motion")
        self.assertEqual(args_motion.roi, "10,20,100,80")
        self.assertEqual(args_motion.format, "json")

        args_compare = parser.parse_args(
            ["compare", "--arc", "/tmp/a.png", "--riarc", "/tmp/r.png", "--out", "/tmp/c.png"]
        )
        self.assertEqual(args_compare.command, "compare")

        args_binary = parser.parse_args(
            ["probe-binary", "--app", "/Applications/Arc.app", "--query", "Sidebar", "--assets-only"]
        )
        self.assertEqual(args_binary.command, "probe-binary")
        self.assertTrue(args_binary.assets_only)

    def test_step_validation_accepts_inline_and_file_and_rejects_invalid(self):
        steps = probe.parse_interaction_steps(
            json.dumps(
                [
                    {"action": "activate"},
                    {"action": "hover", "x": 42, "y": 510, "wait_ms": 120},
                    {"action": "capture", "name": "hover"},
                ]
            )
        )
        self.assertEqual([s["action"] for s in steps], ["activate", "hover", "capture"])

        with tempfile.TemporaryDirectory() as tmpdir:
            path = Path(tmpdir) / "steps.json"
            path.write_text(
                json.dumps({"steps": [{"action": "key", "key": "l", "modifiers": ["cmd"]}]}),
                encoding="utf-8",
            )
            loaded = probe.parse_interaction_steps(str(path))
            self.assertEqual(loaded[0]["action"], "key")
            self.assertEqual(loaded[0]["modifiers"], ["cmd"])

        with self.assertRaises(probe.ProbeError) as ctx:
            probe.parse_interaction_steps(json.dumps([{"action": "hover", "x": 10}]))
        self.assertEqual(ctx.exception.kind, "invalid_input")

        with self.assertRaises(probe.ProbeError) as ctx2:
            probe.parse_interaction_steps(json.dumps([{"action": "teleport"}]))
        self.assertEqual(ctx2.exception.kind, "invalid_input")


class CoordinateTransformTests(unittest.TestCase):
    def test_parse_rect_and_rejects_malformed_rects(self):
        rect = probe.parse_rect("12.5, 24, 260, 800")
        self.assertEqual(rect, probe.Rect(12.5, 24.0, 260.0, 800.0))

        for bad in ("1,2,3", "1,2,0,10", "1,2,10,-5", "a,b,10,10", "nan,0,10,10"):
            with self.assertRaises(probe.ProbeError):
                probe.parse_rect(bad)

    def test_relative_to_screen_and_retina_pixel_crop(self):
        win = probe.Rect(100.0, 50.0, 1000.0, 700.0)
        self.assertEqual(probe.relative_point_to_screen(win, 25.0, 40.0), (125.0, 90.0))
        self.assertEqual(
            probe.relative_rect_to_screen(win, probe.Rect(10.0, 20.0, 200.0, 300.0)),
            probe.Rect(110.0, 70.0, 200.0, 300.0),
        )

        # 2x Retina points -> exact pixel crop
        px, py, pw, ph = probe.relative_rect_to_pixel_crop(
            probe.Rect(10.0, 20.0, 240.0, 100.0),
            window_frame=win,
            backing_scale=2.0,
            image_width=2000,
            image_height=1400,
            coords="points",
        )
        self.assertEqual((px, py, pw, ph), (20, 40, 480, 200))

        # Direct pixels + edge clamping
        px2, py2, pw2, ph2 = probe.relative_rect_to_pixel_crop(
            probe.Rect(1950.0, 1380.0, 200.0, 100.0),
            window_frame=win,
            backing_scale=2.0,
            image_width=2000,
            image_height=1400,
            coords="pixels",
        )
        self.assertEqual((px2, py2, pw2, ph2), (1950, 1380, 50, 20))

    def test_named_regions_map_relative_to_window_frame(self):
        win = probe.Rect(50.0, 80.0, 1200.0, 800.0)
        sidebar = probe.resolve_named_region("sidebar", win)
        self.assertEqual(sidebar, probe.Rect(50.0, 80.0, 320.0, 800.0))

        toolbar = probe.resolve_named_region("toolbar", win)
        self.assertEqual(toolbar, probe.Rect(50.0, 80.0, 1200.0, 72.0))

        custom = probe.resolve_named_region("15,25,100,200", win)
        self.assertEqual(custom, probe.Rect(65.0, 105.0, 100.0, 200.0))


class MotionCurveAnalysisTests(unittest.TestCase):
    def test_synthetic_rgba_frames_detect_translation_scale_opacity_and_spring_overshoot(self):
        # 60x80 ROI at 100 fps (10ms per frame):
        # Frame 0: blank dark baseline
        # Frame 1: fades in at y=10, 12x12 (50% intensity)
        # Frame 2: moves down to y=20, 16x16 (80% intensity)
        # Frame 3: spring overshoots down to y=34, 24x24 (100% intensity)
        # Frame 4: settles back at y=28, 20x20 (100% intensity)
        # Frame 5: settled identical to frame 4
        bg = (10, 10, 10, 255)
        frames = [
            make_rect_frame(60, 80, bg, None, bg),
            make_rect_frame(60, 80, bg, (20, 10, 12, 12), (110, 110, 110, 255)),
            make_rect_frame(60, 80, bg, (20, 20, 16, 16), (170, 170, 170, 255)),
            make_rect_frame(60, 80, bg, (20, 34, 24, 24), (210, 210, 210, 255)),
            make_rect_frame(60, 80, bg, (20, 28, 20, 20), (210, 210, 210, 255)),
            make_rect_frame(60, 80, bg, (20, 28, 20, 20), (210, 210, 210, 255)),
        ]

        metrics = probe.extract_frame_metrics_from_rgba(frames, fps=100.0, pixel_threshold=12.0)
        summary = probe.summarize_motion_curve(metrics, fps=100.0)

        self.assertEqual(summary.active_start_frame, 1)
        self.assertEqual(summary.active_end_frame, 4)
        self.assertAlmostEqual(summary.duration_ms, 30.0, places=2)
        self.assertGreater(summary.total_dy, 0.0)
        self.assertGreater(summary.peak_dy, summary.total_dy)
        self.assertGreater(summary.overshoot_dy, 0.0)
        self.assertGreater(summary.overshoot_ratio, 0.2)
        self.assertAlmostEqual(summary.settled_scale, 1.0, places=3)
        self.assertAlmostEqual(summary.max_scale, 1.2, places=3)
        self.assertAlmostEqual(summary.scale_overshoot, 0.2, places=3)
        self.assertAlmostEqual(metrics[1].opacity_proxy, 0.5, places=2)
        self.assertAlmostEqual(metrics[4].opacity_proxy, 1.0, places=2)

        markdown = probe.format_motion_markdown(summary)
        self.assertIn("### Motion Summary", markdown)
        self.assertIn("| Frame | Time (ms) |", markdown)

    def test_negative_y_overshoot_and_static_sequence(self):
        # Upward motion: dy goes 0 -> -10 -> -15 (overshoot) -> -12 (settled)
        metrics = [
            probe.FrameMotionMetric(0, 0.0, 0.0, 0.0, 0.0, None, None, None, 0.0, 0.0, 0.0, 0.0),
            probe.FrameMotionMetric(1, 10.0, 5.0, 5.0, 0.1, {"x": 0, "y": 20, "width": 10, "height": 10}, 5.0, 25.0, 0.0, 0.0, 0.9, 0.6),
            probe.FrameMotionMetric(2, 20.0, 8.0, 3.0, 0.1, {"x": 0, "y": 10, "width": 10, "height": 10}, 5.0, 15.0, 0.0, -10.0, 1.0, 0.9),
            probe.FrameMotionMetric(3, 30.0, 9.0, 2.0, 0.1, {"x": 0, "y": 5, "width": 11, "height": 11}, 5.0, 10.0, 0.0, -15.0, 1.1, 1.0),
            probe.FrameMotionMetric(4, 40.0, 8.5, 1.0, 0.1, {"x": 0, "y": 8, "width": 10, "height": 10}, 5.0, 13.0, 0.0, -12.0, 1.0, 1.0),
            probe.FrameMotionMetric(5, 50.0, 8.5, 0.0, 0.1, {"x": 0, "y": 8, "width": 10, "height": 10}, 5.0, 13.0, 0.0, -12.0, 1.0, 1.0),
        ]
        summary = probe.summarize_motion_curve(metrics, fps=100.0)
        self.assertEqual(summary.total_dy, -12.0)
        self.assertEqual(summary.peak_dy, -15.0)
        self.assertAlmostEqual(summary.overshoot_dy, 3.0, places=3)
        self.assertAlmostEqual(summary.overshoot_ratio, 0.25, places=3)
        self.assertAlmostEqual(summary.scale_overshoot, 0.1, places=3)

        # Static sequence produces zero duration
        static = [
            probe.FrameMotionMetric(i, i * 10.0, 0.0, 0.0, 0.0, None, None, None, 0.0, 0.0, 0.0, 0.0)
            for i in range(4)
        ]
        static_summary = probe.summarize_motion_curve(static, fps=100.0)
        self.assertIsNone(static_summary.active_start_frame)
        self.assertEqual(static_summary.duration_ms, 0.0)


class ComparisonAndPNGCodecTests(unittest.TestCase):
    def test_compare_identical_and_mismatched_images_and_contact_sheet(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            arc_png = root / "arc.png"
            riarc_png = root / "riarc.png"
            sheet_png = root / "sheet.png"
            diff_png = root / "diff.png"

            img_a = make_rect_frame(80, 60, (30, 30, 40, 255), (10, 10, 20, 20), (200, 210, 220, 255))
            probe.encode_png_rgba(img_a, arc_png)
            probe.encode_png_rgba(img_a, riarc_png)

            same_summary = probe.compose_contact_sheet(
                arc_png, riarc_png, sheet_png, renderer="python"
            )
            self.assertTrue(same_summary.size_match)
            self.assertEqual(same_summary.mean_abs_diff, 0.0)
            self.assertEqual(same_summary.diff_pixel_count, 0)
            self.assertEqual(same_summary.similarity_score, 1.0)
            self.assertEqual(same_summary.renderer, "python")
            self.assertEqual(probe.read_png_dimensions(sheet_png), (80 + 4 + 80, 64 + 60))

            # Now test differing dimensions and pixel delta + diff heatmap
            img_b = make_rect_frame(90, 50, (30, 30, 40, 255), (10, 10, 20, 20), (100, 110, 120, 255))
            probe.encode_png_rgba(img_b, riarc_png)
            diff_summary = probe.compose_contact_sheet(
                arc_png,
                riarc_png,
                sheet_png,
                diff_out=diff_png,
                pixel_threshold=8,
                renderer="python",
            )
            self.assertFalse(diff_summary.size_match)
            self.assertEqual(diff_summary.width_delta, 10)
            self.assertEqual(diff_summary.height_delta, -10)
            self.assertEqual(diff_summary.overlap_width, 80)
            self.assertEqual(diff_summary.overlap_height, 50)
            self.assertEqual(diff_summary.diff_pixel_count, 20 * 20)
            self.assertAlmostEqual(diff_summary.diff_pixel_ratio, 400 / 4000, places=5)
            self.assertEqual(probe.read_png_dimensions(diff_png), (80, 50))
            self.assertEqual(probe.read_png_dimensions(sheet_png), (80 + 4 + 90, 64 + 60))


class ErrorReportingAndWorkflowTests(unittest.TestCase):
    def test_clean_error_when_target_app_is_not_running(self):
        bridge = FakeBridge(screen_ok=True, ax_ok=True, windows=[])
        stderr = io.StringIO()
        with contextlib.redirect_stderr(stderr):
            code = probe.main(["inspect-app", "--app", "Arc"], bridge=bridge)
        self.assertEqual(code, 3)
        self.assertIn("app_not_running", stderr.getvalue())
        self.assertIn("Arc", stderr.getvalue())

    def test_clean_error_when_permissions_missing(self):
        sample_window = [
            {
                "window_id": 42,
                "owner_name": "Arc",
                "pid": 1234,
                "bundle_id": "company.thebrowser.Browser",
                "title": "Arc",
                "layer": 0,
                "frame": {"x": 100, "y": 50, "width": 1000, "height": 700},
                "backing_scale": 2.0,
                "is_onscreen": True,
                "appearance": "dark",
            }
        ]
        # Missing Accessibility for inspect-app
        no_ax = FakeBridge(screen_ok=True, ax_ok=False, windows=sample_window)
        err_ax = io.StringIO()
        with contextlib.redirect_stderr(err_ax):
            code_ax = probe.main(["inspect-app", "--app", "Arc"], bridge=no_ax)
        self.assertEqual(code_ax, 2)
        self.assertIn("Accessibility permission is required", err_ax.getvalue())

        # Missing Screen Recording for capture-window
        no_scr = FakeBridge(screen_ok=False, ax_ok=True, windows=sample_window)
        err_scr = io.StringIO()
        with tempfile.TemporaryDirectory() as tmpdir:
            with contextlib.redirect_stderr(err_scr):
                code_scr = probe.main(
                    ["capture-window", "--app", "Arc", "--out", str(Path(tmpdir) / "win.png")],
                    bridge=no_scr,
                )
        self.assertEqual(code_scr, 2)
        self.assertIn("Screen Recording permission is required", err_scr.getvalue())

    def test_interact_and_capture_executes_relative_events_and_writes_manifest(self):
        sample_window = [
            {
                "window_id": 99,
                "owner_name": "Arc",
                "pid": 5678,
                "bundle_id": "company.thebrowser.Browser",
                "title": "Arc",
                "layer": 0,
                "frame": {"x": 100, "y": 60, "width": 100, "height": 60},
                "backing_scale": 2.0,
                "is_onscreen": True,
                "appearance": "dark",
            }
        ]
        bridge = FakeBridge(screen_ok=True, ax_ok=True, windows=sample_window)
        steps = [
            {"action": "activate"},
            {"action": "hover", "x": 15, "y": 25},
            {"action": "click", "x": 20, "y": 30},
            {"action": "key", "key": "escape"},
            {"action": "capture", "name": "after", "crop": "10,10,40,20"},
        ]
        with tempfile.TemporaryDirectory() as tmpdir:
            out_dir = Path(tmpdir) / "session"
            stdout = io.StringIO()
            with contextlib.redirect_stdout(stdout):
                code = probe.main(
                    [
                        "interact-and-capture",
                        "--app",
                        "Arc",
                        "--steps",
                        json.dumps(steps),
                        "--out-dir",
                        str(out_dir),
                    ],
                    bridge=bridge,
                )
            self.assertEqual(code, 0)
            self.assertTrue((out_dir / "after.png").is_file())
            self.assertTrue((out_dir / "manifest.json").is_file())
            # 100x60 logical window captured as 200x120 PNG => 40x20pt crop becomes 80x40px
            self.assertEqual(probe.read_png_dimensions(out_dir / "after.png"), (80, 40))
            self.assertIn(("activate", 5678), bridge.events)
            self.assertIn(("move", 115.0, 85.0), bridge.events)
            self.assertIn(("click", 120.0, 90.0, "left", 1), bridge.events)
            self.assertIn(("key", "escape", []), bridge.events)

    def test_probe_binary_reads_resources_assets_and_symbols(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            app = Path(tmpdir) / "MockArc.app"
            res_bundle = app / "Contents/Resources/ARC_Sidebar.bundle/Contents/Resources"
            res_bundle.mkdir(parents=True)
            (res_bundle / "Assets.car").write_bytes(b"mock")
            (res_bundle / "sidebar-icon.pdf").write_bytes(b"mock")
            macos = app / "Contents/MacOS"
            macos.mkdir(parents=True)
            (macos / "MockArc").write_bytes(b"binary")
            with (app / "Contents/Info.plist").open("wb") as handle:
                plistlib.dump({"CFBundleExecutable": "MockArc"}, handle)

            def fake_run(cmd, **kwargs):
                exe = Path(cmd[0]).name
                if exe == "assetutil":
                    payload = [
                        {"AssetStorageVersion": "mock"},
                        {
                            "Name": "space-switcher",
                            "RenditionName": "space-switcher.pdf",
                            "AssetType": "Image",
                            "Scale": 2,
                            "PixelWidth": 32,
                            "PixelHeight": 32,
                        },
                    ]
                    return subprocess.CompletedProcess(cmd, 0, json.dumps(payload), "")
                if exe == "nm":
                    return subprocess.CompletedProcess(
                        cmd, 0, "_$s7Sidebar13SpaceSwitcherC\n_$s7Other4FooV\n", ""
                    )
                if exe == "swift-demangle":
                    return subprocess.CompletedProcess(cmd, 0, "Sidebar.SpaceSwitcher\n", "")
                if exe == "strings":
                    return subprocess.CompletedProcess(
                        cmd, 0, "SpaceSwitcherConstants\nunrelated\n", ""
                    )
                return subprocess.CompletedProcess(cmd, 1, "", "")

            result = probe.probe_app_bundle(app, "space", run_cmd=fake_run)
            self.assertEqual(result["catalogs_scanned"], 1)
            self.assertEqual(result["assets"][0]["name"], "space-switcher")
            self.assertEqual(result["symbols"][0]["demangled"], "Sidebar.SpaceSwitcher")
            self.assertEqual(result["binary_strings"], ["SpaceSwitcherConstants"])


if __name__ == "__main__":
    unittest.main()
