#!/usr/bin/env python3
"""Tier 3 Arc Parity Live Observer: dual-app interactive driver and comparator.

Executes declarative live_actions from tests/arc_parity/scenarios.json against
/Applications/Arc.app (read-only/non-destructive window attachment) and
build/Riarc.app (launched with an isolated temporary --user-data-dir that is
always cleaned up on exit), reusing scripts/arc_parity_probe.py for window
discovery, AX inspection, 2x Retina capture, motion curve extraction, and
side-by-side contact sheet generation.

Safety invariants:
- Strictly pre-flights macOS Screen Recording and Accessibility TCC permissions
  and returns an explicit 'blocked_tcc' verdict when either is missing.
- Never modifies Arc user data, never touches the system clipboard, and never
  leaves temporary RiArc profiles behind.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass
import json
import math
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
from typing import Any, Callable, Sequence

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import arc_parity_probe as probe

REPO_ROOT = SCRIPT_DIR.parent
DEFAULT_ARC_APP = Path("/Applications/Arc.app")
DEFAULT_RIARC_APP = REPO_ROOT / "build" / "Riarc.app"

VALID_LIVE_ACTIONS = {
    "hover",
    "dwell_ms",
    "click",
    "right_click",
    "drag",
    "hotkey",
    "capture_still",
    "capture_motion_fps",
}

TCC_SETTINGS_MAP: dict[str, dict[str, str]] = {
    "Screen Recording": {
        "settings_path": (
            "System Settings > Privacy & Security > Screen & System Audio Recording"
        ),
        "settings_url": (
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        ),
    },
    "Accessibility": {
        "settings_path": "System Settings > Privacy & Security > Accessibility",
        "settings_url": (
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        ),
    },
}

SURFACE_TO_AX_REGION: dict[str, str] = {
    "sidebar": "sidebar",
    "sidebar_folders": "sidebar",
    "sidebar_tabs": "sidebar",
    "inline_url_bar": "sidebar",
    "space_bar": "sidebar",
    "space_paging": "sidebar",
    "folder_preview": "popover",
    "plus_popover": "popover",
    "space_icon_picker": "popover",
    "theme_editor": "popover",
    "command_bar": "modal",
    "peek_sheet": "modal",
    "modal_alert": "modal",
}


@dataclass(frozen=True)
class TCCPreflightResult:
    ready: bool
    screen_recording: bool
    accessibility: bool
    missing_permissions: list[str]
    remediation: list[dict[str, str]]

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def preflight_tcc(bridge: probe.MacOSBridge | None = None) -> TCCPreflightResult:
    """Check macOS Screen Recording and Accessibility permissions without workarounds."""
    active_bridge = bridge or LiveMacOSBridge()
    if sys.platform != "darwin" and bridge is None:
        missing = ["Screen Recording", "Accessibility"]
        return TCCPreflightResult(
            ready=False,
            screen_recording=False,
            accessibility=False,
            missing_permissions=missing,
            remediation=[
                {"permission": perm, **TCC_SETTINGS_MAP[perm]} for perm in missing
            ],
        )

    screen_ok = bool(active_bridge.has_screen_recording_permission())
    ax_ok = bool(active_bridge.has_accessibility_permission())
    missing: list[str] = []
    if not screen_ok:
        missing.append("Screen Recording")
    if not ax_ok:
        missing.append("Accessibility")

    return TCCPreflightResult(
        ready=(screen_ok and ax_ok),
        screen_recording=screen_ok,
        accessibility=ax_ok,
        missing_permissions=missing,
        remediation=[
            {"permission": perm, **TCC_SETTINGS_MAP[perm]} for perm in missing
        ],
    )


def open_tcc_settings(
    missing_permissions: Sequence[str],
    *,
    run_cmd: Callable[..., subprocess.CompletedProcess[str]] = subprocess.run,
) -> list[str]:
    """Open macOS System Settings panes for the specified missing TCC permissions."""
    opened: list[str] = []
    open_bin = shutil.which("open") or "/usr/bin/open"
    for perm in missing_permissions:
        info = TCC_SETTINGS_MAP.get(perm)
        if not info:
            continue
        url = info["settings_url"]
        res = run_cmd([open_bin, url], capture_output=True, text=True, check=False)
        if res.returncode == 0:
            opened.append(url)
    return opened


class LiveMacOSBridge(probe.MacOSBridge):
    """Extends MacOSBridge with smooth interpolated mouse drag events."""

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
        cf, cg, _ = self._load_frameworks()
        step_count = max(2, int(steps))
        step_sleep = max(0.0, (duration_ms / 1000.0) / step_count)

        self.post_mouse_move(from_x, from_y)
        time.sleep(0.015)

        down = cg.CGEventCreateMouseEvent(None, 1, probe._CGPoint(from_x, from_y), 0)
        try:
            cg.CGEventPost(0, down)
        finally:
            cf.CFRelease(down)

        for idx in range(1, step_count + 1):
            frac = idx / step_count
            cx = from_x + (to_x - from_x) * frac
            cy = from_y + (to_y - from_y) * frac
            drag_evt = cg.CGEventCreateMouseEvent(None, 6, probe._CGPoint(cx, cy), 0)
            try:
                cg.CGEventPost(0, drag_evt)
            finally:
                cf.CFRelease(drag_evt)
            if step_sleep > 0:
                time.sleep(step_sleep)

        up = cg.CGEventCreateMouseEvent(None, 2, probe._CGPoint(to_x, to_y), 0)
        try:
            cg.CGEventPost(0, up)
        finally:
            cf.CFRelease(up)


def validate_live_actions(actions: Sequence[dict[str, Any]]) -> list[dict[str, Any]]:
    """Validate declarative live_actions from scenarios.json."""
    if not isinstance(actions, Sequence) or isinstance(actions, (str, bytes)):
        raise probe.ProbeError("live_actions must be a list of action objects.", kind="invalid_input")

    validated: list[dict[str, Any]] = []
    for idx, raw in enumerate(actions):
        if not isinstance(raw, dict):
            raise probe.ProbeError(f"live_actions[{idx}] must be an object.", kind="invalid_input")
        action = str(raw.get("action", "")).strip().lower()
        if action not in VALID_LIVE_ACTIONS:
            raise probe.ProbeError(
                f"live_actions[{idx}] has unsupported action '{action}'. "
                f"Expected one of: {', '.join(sorted(VALID_LIVE_ACTIONS))}.",
                kind="invalid_input",
            )
        if action in ("hover", "click", "right_click"):
            if "x" not in raw or "y" not in raw:
                raise probe.ProbeError(
                    f"live_actions[{idx}] ('{action}') requires numeric 'x' and 'y'.",
                    kind="invalid_input",
                )
        elif action == "dwell_ms":
            if "ms" not in raw or float(raw["ms"]) < 0:
                raise probe.ProbeError(
                    f"live_actions[{idx}] ('dwell_ms') requires non-negative 'ms'.",
                    kind="invalid_input",
                )
        elif action == "drag":
            for field in ("from_x", "from_y", "to_x", "to_y"):
                if field not in raw:
                    raise probe.ProbeError(
                        f"live_actions[{idx}] ('drag') requires '{field}'.",
                        kind="invalid_input",
                    )
        elif action == "hotkey":
            if not raw.get("key"):
                raise probe.ProbeError(
                    f"live_actions[{idx}] ('hotkey') requires 'key'.",
                    kind="invalid_input",
                )
        elif action == "capture_still":
            if not raw.get("name"):
                raise probe.ProbeError(
                    f"live_actions[{idx}] ('capture_still') requires 'name'.",
                    kind="invalid_input",
                )
        elif action == "capture_motion_fps":
            if not raw.get("name"):
                raise probe.ProbeError(
                    f"live_actions[{idx}] ('capture_motion_fps') requires 'name'.",
                    kind="invalid_input",
                )
            fps = float(raw.get("fps", 60))
            if fps <= 0:
                raise probe.ProbeError(
                    f"live_actions[{idx}] ('capture_motion_fps') fps must be positive.",
                    kind="invalid_input",
                )
            if "trigger" in raw and raw["trigger"] is not None:
                validate_live_actions([raw["trigger"]])

        validated.append({**raw, "action": action})
    return validated


class IsolatedRiArcSession:
    """Launch build/Riarc.app with an isolated temporary --user-data-dir and clean up on exit."""

    def __init__(
        self,
        app_path: Path = DEFAULT_RIARC_APP,
        *,
        bridge: probe.MacOSBridge | None = None,
        launch_timeout_s: float = 12.0,
        poll_interval_s: float = 0.25,
        popen_factory: Callable[..., Any] = subprocess.Popen,
    ) -> None:
        self.app_path = app_path
        self.bridge = bridge or LiveMacOSBridge()
        self.launch_timeout_s = launch_timeout_s
        self.poll_interval_s = poll_interval_s
        self.popen_factory = popen_factory
        self.user_data_dir: Path | None = None
        self.process: Any = None
        self.window: probe.WindowInfo | None = None

    def _executable_path(self) -> Path:
        return self.app_path / "Contents" / "MacOS" / "RiArc"

    def __enter__(self) -> "IsolatedRiArcSession":
        exe = self._executable_path()
        if not exe.is_file():
            raise probe.ProbeError(
                f"RiArc binary not found at {exe}. Run 'make package' first.",
                kind="missing_app",
            )
        self.user_data_dir = Path(tempfile.mkdtemp(prefix="riarc_parity_profile_"))
        cmd = [str(exe), f"--user-data-dir={self.user_data_dir}"]
        self.process = self.popen_factory(
            cmd,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

        deadline = time.monotonic() + self.launch_timeout_s
        while time.monotonic() < deadline:
            discovery = self.bridge.discover_app_windows("RiArc")
            matching = [
                w
                for w in discovery.get("windows", [])
                if self.process is None or int(w.get("pid", -1)) == int(self.process.pid)
            ]
            if matching:
                self.window = probe.select_target_window(
                    {"windows": matching, "global_appearance": discovery.get("global_appearance", "dark")},
                    "RiArc",
                )
                return self
            if self.process is not None and self.process.poll() is not None:
                raise probe.ProbeError(
                    f"RiArc exited prematurely with code {self.process.returncode}.",
                    kind="launch_failed",
                )
            time.sleep(self.poll_interval_s)

        raise probe.ProbeError(
            f"Timed out waiting {self.launch_timeout_s:.1f}s for isolated RiArc window.",
            kind="launch_timeout",
        )

    def __exit__(self, exc_type: Any, exc: Any, tb: Any) -> None:
        try:
            if self.process is not None and self.process.poll() is None:
                self.process.terminate()
                try:
                    self.process.wait(timeout=3.0)
                except subprocess.TimeoutExpired:
                    self.process.kill()
                    self.process.wait(timeout=2.0)
        finally:
            if self.user_data_dir is not None and self.user_data_dir.exists():
                shutil.rmtree(self.user_data_dir, ignore_errors=True)
            self.process = None


def _capture_motion_burst_frames(
    bridge: probe.MacOSBridge,
    target: probe.WindowInfo,
    *,
    fps: float,
    duration_ms: int,
    crop_spec: str | None,
    pixel_threshold: float,
    trigger_fn: Callable[[], None] | None,
    out_dir: Path,
    sleep_fn: Callable[[float], None] = time.sleep,
) -> probe.MotionAnalysisResult:
    """Capture a cropped burst of window frames and extract motion curves."""
    out_dir.mkdir(parents=True, exist_ok=True)
    frames_dir = out_dir / "frames"
    frames_dir.mkdir(parents=True, exist_ok=True)

    crop_rect = probe.parse_rect(crop_spec) if crop_spec else None
    interval_s = 1.0 / max(1.0, fps)
    frame_count = max(3, min(180, int(round((duration_ms / 1000.0) * fps))))
    trigger_frame = max(1, frame_count // 6)

    rgba_frames: list[probe.RGBAImage] = []
    with tempfile.TemporaryDirectory(prefix="arc_parity_burst_") as tmpdir:
        tmp_root = Path(tmpdir)
        for idx in range(frame_count):
            if idx == trigger_frame and trigger_fn is not None:
                trigger_fn()
            raw_path = tmp_root / f"raw_{idx:04d}.png"
            bridge.capture_window_png(target.window_id, raw_path, include_cursor=False)
            full_img = probe.decode_png_rgba(raw_path)
            if crop_rect is not None:
                px, py, pw, ph = probe.relative_rect_to_pixel_crop(
                    crop_rect,
                    target.frame,
                    target.backing_scale,
                    full_img.width,
                    full_img.height,
                    coords="points",
                )
                frame_img = probe.crop_rgba_image(full_img, px, py, pw, ph)
            else:
                frame_img = full_img
            probe.encode_png_rgba(frame_img, frames_dir / f"frame_{idx:04d}.png")
            rgba_frames.append(frame_img)
            if idx + 1 < frame_count and interval_s > 0:
                sleep_fn(interval_s)

    metrics = probe.extract_frame_metrics_from_rgba(
        rgba_frames,
        fps=fps,
        pixel_threshold=pixel_threshold,
    )
    summary = probe.summarize_motion_curve(metrics, fps=fps)
    (out_dir / "motion_curve.json").write_text(
        json.dumps(summary.to_dict(), indent=2) + "\n", encoding="utf-8"
    )
    (out_dir / "motion_curve.md").write_text(
        probe.format_motion_markdown(summary), encoding="utf-8"
    )
    return summary


def execute_scenario_on_app(
    bridge: probe.MacOSBridge,
    *,
    app_name: str,
    scenario: dict[str, Any],
    out_dir: Path,
    window_id: int | None = None,
    prefer_video_capture: bool = True,
    sleep_fn: Callable[[float], None] = time.sleep,
) -> dict[str, Any]:
    """Execute declarative live_actions for one scenario against a single running app."""
    actions = validate_live_actions(scenario.get("live_actions") or [])
    discovery = bridge.discover_app_windows(app_name, include_overlays=window_id is not None)
    target = probe.select_target_window(discovery, app_name, window_id=window_id)
    out_dir.mkdir(parents=True, exist_ok=True)

    surface = str(scenario.get("surface", "full"))
    ax_region = SURFACE_TO_AX_REGION.get(surface, "full")
    ax_summary: dict[str, Any] = {"region": ax_region, "root_count": 0}
    try:
        ax_tree = bridge.dump_ax_tree(
            target.pid,
            target.frame,
            region_rect=probe.resolve_named_region(ax_region, target.frame),
            max_depth=4,
            max_nodes=120,
        )
        ax_summary["root_count"] = len(ax_tree)
        (out_dir / "ax_tree.json").write_text(
            json.dumps(ax_tree, indent=2) + "\n", encoding="utf-8"
        )
    except probe.ProbeError as exc:
        ax_summary["error"] = str(exc)

    bridge.activate_app(target.pid)

    stills: list[dict[str, Any]] = []
    motions: list[dict[str, Any]] = []
    step_logs: list[dict[str, Any]] = []

    def resolve_xy(step: dict[str, Any], x_key: str = "x", y_key: str = "y") -> tuple[float, float]:
        if step.get("coords") == "screen":
            return (float(step[x_key]), float(step[y_key]))
        return probe.relative_point_to_screen(target.frame, float(step[x_key]), float(step[y_key]))

    def run_single_action(step: dict[str, Any]) -> dict[str, Any]:
        action = step["action"]
        rec: dict[str, Any] = {"action": action}
        if action == "hover":
            sx, sy = resolve_xy(step)
            bridge.post_mouse_move(sx, sy)
            rec["screen_point"] = {"x": sx, "y": sy}
        elif action == "dwell_ms":
            ms = float(step["ms"])
            if ms > 0:
                sleep_fn(ms / 1000.0)
            rec["ms"] = ms
        elif action == "click":
            sx, sy = resolve_xy(step)
            bridge.post_mouse_click(sx, sy, button="left", click_count=1)
            rec["screen_point"] = {"x": sx, "y": sy}
        elif action == "right_click":
            sx, sy = resolve_xy(step)
            bridge.post_mouse_click(sx, sy, button="right", click_count=1)
            rec["screen_point"] = {"x": sx, "y": sy}
        elif action == "drag":
            fx, fy = resolve_xy(step, "from_x", "from_y")
            tx, ty = resolve_xy(step, "to_x", "to_y")
            duration_ms = int(step.get("duration_ms", 240))
            steps = int(step.get("steps", 12))
            if hasattr(bridge, "post_mouse_drag"):
                bridge.post_mouse_drag(fx, fy, tx, ty, duration_ms=duration_ms, steps=steps)
            else:
                bridge.post_mouse_move(fx, fy)
                bridge.post_mouse_move(tx, ty)
            rec["from"] = {"x": fx, "y": fy}
            rec["to"] = {"x": tx, "y": ty}
            rec["duration_ms"] = duration_ms
        elif action == "hotkey":
            key = str(step["key"])
            mods = [str(m) for m in step.get("modifiers", [])]
            bridge.post_key(key, mods)
            rec["key"] = key
            rec["modifiers"] = mods
        elif action == "capture_still":
            name = Path(str(step["name"])).name
            stem = name[:-4] if name.endswith(".png") else name
            dest = out_dir / f"{stem}.png"
            cap_meta = probe.run_capture_window(
                bridge,
                app_name=app_name,
                out_path=dest,
                crop_spec=str(step["crop"]) if step.get("crop") else None,
                coords=str(step.get("coords", "points")),
                window_id=target.window_id,
                include_cursor=bool(step.get("include_cursor", False)),
            )
            still_entry = {
                "name": stem,
                "path": str(dest),
                "pixel_size": cap_meta["pixel_size"],
            }
            stills.append(still_entry)
            rec["still"] = still_entry
        elif action == "capture_motion_fps":
            name = Path(str(step["name"])).name
            fps = float(step.get("fps", 60))
            duration_ms = int(step.get("duration_ms", 600))
            crop_spec = str(step["crop"]) if step.get("crop") else None
            pixel_threshold = float(step.get("pixel_threshold", 12.0))
            motion_dir = out_dir / f"motion_{name}"
            trigger = step.get("trigger")

            def fire_trigger() -> None:
                if isinstance(trigger, dict):
                    run_single_action(validate_live_actions([trigger])[0])

            use_video = (
                prefer_video_capture
                and shutil.which("ffmpeg") is not None
                and shutil.which("ffprobe") is not None
                and shutil.which("screencapture") is not None
            )
            if use_video:
                rec_rect = (
                    probe.relative_rect_to_screen(target.frame, probe.parse_rect(crop_spec))
                    if crop_spec
                    else target.frame
                )
                video_path = motion_dir / f"{name}.mov"
                motion_dir.mkdir(parents=True, exist_ok=True)
                proc = bridge.start_screen_rect_video(rec_rect, duration_ms, video_path)
                pre_roll_ms = int(step.get("pre_roll_ms", 120))
                if pre_roll_ms > 0:
                    sleep_fn(pre_roll_ms / 1000.0)
                fire_trigger()
                _stdout, stderr = proc.communicate(timeout=max(10.0, duration_ms / 1000.0 + 10.0))
                if proc.returncode != 0 or not video_path.is_file():
                    raise probe.ProbeError(
                        f"Motion video capture failed: {stderr.strip() or 'screencapture error'}",
                        kind="capture_failed",
                    )
                motion_result, _md = probe.run_analyze_motion(
                    video_path=video_path,
                    roi_spec=None,
                    out_dir=motion_dir,
                    fps_override=fps,
                    pixel_threshold=pixel_threshold,
                )
            else:
                motion_result = _capture_motion_burst_frames(
                    bridge,
                    target,
                    fps=fps,
                    duration_ms=duration_ms,
                    crop_spec=crop_spec,
                    pixel_threshold=pixel_threshold,
                    trigger_fn=fire_trigger if isinstance(trigger, dict) else None,
                    out_dir=motion_dir,
                    sleep_fn=sleep_fn,
                )

            motion_entry = {
                "name": name,
                "output_dir": str(motion_dir),
                "summary": {
                    "fps": motion_result.fps,
                    "total_frames": motion_result.total_frames,
                    "duration_ms": round(motion_result.duration_ms, 2),
                    "total_dx": round(motion_result.total_dx, 2),
                    "total_dy": round(motion_result.total_dy, 2),
                    "overshoot_dy": round(motion_result.overshoot_dy, 2),
                    "overshoot_ratio": round(motion_result.overshoot_ratio, 4),
                    "min_scale": round(motion_result.min_scale, 4),
                    "max_scale": round(motion_result.max_scale, 4),
                    "settled_scale": round(motion_result.settled_scale, 4),
                    "scale_overshoot": round(motion_result.scale_overshoot, 4),
                    "peak_pixel_delta": round(motion_result.peak_pixel_delta, 3),
                },
            }
            motions.append(motion_entry)
            rec["motion"] = motion_entry
        return rec

    for step in actions:
        step_logs.append(run_single_action(step))

    return {
        "app": app_name,
        "window": target.to_dict(),
        "ax_summary": ax_summary,
        "stills": stills,
        "motions": motions,
        "steps": step_logs,
    }


def evaluate_live_invariants(
    invariants: dict[str, Any],
    *,
    comparison: probe.ComparisonSummary | None,
    riarc_motion: dict[str, Any] | None,
    arc_motion: dict[str, Any] | None,
) -> dict[str, Any]:
    """Evaluate quantitative live invariants from scenarios.json."""
    checks: list[dict[str, Any]] = []

    if comparison is not None and "min_similarity_score" in invariants:
        min_sim = float(invariants["min_similarity_score"])
        checks.append(
            {
                "metric": "similarity_score",
                "expected": f">= {min_sim:.3f}",
                "actual": round(comparison.similarity_score, 4),
                "passed": comparison.similarity_score >= min_sim,
            }
        )

    if riarc_motion is not None:
        if "motion_duration_ms" in invariants:
            expected_ms = float(invariants["motion_duration_ms"])
            tol_ms = float(invariants.get("max_duration_tolerance_ms", 100.0))
            actual_ms = float(riarc_motion.get("duration_ms", 0.0))
            passed = abs(actual_ms - expected_ms) <= tol_ms
            entry: dict[str, Any] = {
                "metric": "motion_duration_ms",
                "expected": f"{expected_ms:.1f} +/- {tol_ms:.1f} ms",
                "actual": round(actual_ms, 2),
                "passed": passed,
            }
            if arc_motion is not None:
                entry["arc_actual"] = round(float(arc_motion.get("duration_ms", 0.0)), 2)
                entry["arc_delta_ms"] = round(actual_ms - entry["arc_actual"], 2)
            checks.append(entry)

        if "max_scale_overshoot" in invariants:
            max_so = float(invariants["max_scale_overshoot"])
            actual_so = float(riarc_motion.get("scale_overshoot", 0.0))
            checks.append(
                {
                    "metric": "scale_overshoot",
                    "expected": f"<= {max_so:.4f}",
                    "actual": round(actual_so, 4),
                    "passed": actual_so <= max_so,
                }
            )

    all_passed = all(c["passed"] for c in checks) if checks else True
    return {
        "passed": all_passed,
        "checks": checks,
    }


def run_live_scenario(
    scenario: dict[str, Any],
    *,
    output_dir: Path,
    bridge: probe.MacOSBridge | None = None,
    riarc_app: Path = DEFAULT_RIARC_APP,
    attach_only: bool = False,
    prefer_video_capture: bool = True,
    renderer: str = "auto",
    sleep_fn: Callable[[float], None] = time.sleep,
) -> dict[str, Any]:
    """Run Tier 3 live dual-app observation and comparison for a single scenario."""
    scenario_id = str(scenario.get("id", "unknown"))
    active_bridge = bridge or LiveMacOSBridge()
    tcc = preflight_tcc(active_bridge)

    if not tcc.ready:
        missing_str = ", ".join(tcc.missing_permissions)
        settings_lines = "; ".join(item["settings_path"] for item in tcc.remediation)
        return {
            "scenario_id": scenario_id,
            "status": "blocked_tcc",
            "message": (
                f"Missing macOS TCC permission(s): {missing_str}. "
                f"Grant access in: {settings_lines}."
            ),
            "tcc": tcc.to_dict(),
            "comparison": None,
            "side_by_side_png": None,
            "diff_png": None,
            "invariants": None,
        }

    # Verify Arc is running (never mutate or disrupt Arc user state).
    arc_discovery = active_bridge.discover_app_windows("Arc")
    if not arc_discovery.get("windows"):
        return {
            "scenario_id": scenario_id,
            "status": "blocked_arc_not_running",
            "message": (
                "No visible /Applications/Arc.app window found. "
                "Open Arc.app to capture a live Arc-vs-RiArc side-by-side comparison."
            ),
            "tcc": tcc.to_dict(),
            "comparison": None,
            "side_by_side_png": None,
            "diff_png": None,
            "invariants": None,
        }

    frames_dir = output_dir / "frames"
    frames_dir.mkdir(parents=True, exist_ok=True)
    side_by_side_png = frames_dir / f"{scenario_id}.png"
    diff_png = frames_dir / f"{scenario_id}_diff.png"

    with tempfile.TemporaryDirectory(prefix=f"arc_parity_live_{scenario_id}_") as tmpdir:
        tmp_root = Path(tmpdir)
        arc_out = tmp_root / "arc"
        riarc_out = tmp_root / "riarc"

        arc_run = execute_scenario_on_app(
            active_bridge,
            app_name="Arc",
            scenario=scenario,
            out_dir=arc_out,
            prefer_video_capture=prefer_video_capture,
            sleep_fn=sleep_fn,
        )

        if attach_only:
            riarc_discovery = active_bridge.discover_app_windows("RiArc")
            if not riarc_discovery.get("windows"):
                return {
                    "scenario_id": scenario_id,
                    "status": "blocked_riarc_not_running",
                    "message": (
                        "No visible RiArc window found while --attach-only is active. "
                        "Launch RiArc or omit --attach-only to use an isolated temp profile."
                    ),
                    "tcc": tcc.to_dict(),
                    "arc": arc_run,
                    "comparison": None,
                    "side_by_side_png": None,
                    "diff_png": None,
                    "invariants": None,
                }
            riarc_run = execute_scenario_on_app(
                active_bridge,
                app_name="RiArc",
                scenario=scenario,
                out_dir=riarc_out,
                prefer_video_capture=prefer_video_capture,
                sleep_fn=sleep_fn,
            )
        else:
            with IsolatedRiArcSession(riarc_app, bridge=active_bridge) as session:
                riarc_run = execute_scenario_on_app(
                    active_bridge,
                    app_name="RiArc",
                    scenario=scenario,
                    out_dir=riarc_out,
                    window_id=session.window.window_id if session.window else None,
                    prefer_video_capture=prefer_video_capture,
                    sleep_fn=sleep_fn,
                )

        # Pick last captured still (or last frame from motion burst) for side-by-side PNG.
        arc_png_path: Path | None = None
        riarc_png_path: Path | None = None
        if arc_run["stills"] and riarc_run["stills"]:
            arc_png_path = Path(arc_run["stills"][-1]["path"])
            riarc_png_path = Path(riarc_run["stills"][-1]["path"])
        elif arc_run["motions"] and riarc_run["motions"]:
            arc_frames = sorted((Path(arc_run["motions"][-1]["output_dir"]) / "frames").glob("frame_*.png"))
            riarc_frames = sorted(
                (Path(riarc_run["motions"][-1]["output_dir"]) / "frames").glob("frame_*.png")
            )
            if arc_frames and riarc_frames:
                arc_png_path = arc_frames[-1]
                riarc_png_path = riarc_frames[-1]

        comparison: probe.ComparisonSummary | None = None
        written_sheet: str | None = None
        written_diff: str | None = None
        if arc_png_path and riarc_png_path and arc_png_path.is_file() and riarc_png_path.is_file():
            comparison = probe.compose_contact_sheet(
                arc_png_path,
                riarc_png_path,
                side_by_side_png,
                label_arc=f"Arc ({scenario_id})",
                label_riarc=f"RiArc ({scenario_id})",
                diff_out=diff_png,
                renderer=renderer,
            )
            written_sheet = str(side_by_side_png)
            written_diff = str(diff_png)

        arc_motion_summary = (
            arc_run["motions"][-1]["summary"] if arc_run["motions"] else None
        )
        riarc_motion_summary = (
            riarc_run["motions"][-1]["summary"] if riarc_run["motions"] else None
        )
        invariant_eval = evaluate_live_invariants(
            scenario.get("invariants") or {},
            comparison=comparison,
            riarc_motion=riarc_motion_summary,
            arc_motion=arc_motion_summary,
        )

        status = "pass" if invariant_eval["passed"] else "fail"
        return {
            "scenario_id": scenario_id,
            "status": status,
            "tcc": tcc.to_dict(),
            "arc_window": arc_run["window"],
            "riarc_window": riarc_run["window"],
            "arc_ax_summary": arc_run["ax_summary"],
            "riarc_ax_summary": riarc_run["ax_summary"],
            "arc_motion": arc_motion_summary,
            "riarc_motion": riarc_motion_summary,
            "comparison": comparison.to_dict() if comparison else None,
            "side_by_side_png": written_sheet,
            "diff_png": written_diff,
            "invariants": invariant_eval,
        }
