#!/usr/bin/env python3
"""Unified 3-Tier Arc Observation & Parity Suite CLI.

Orchestrates:
- Tier 1 (Arc Oracle): /Applications/Arc.app Assets.car + binary symbol/string oracle
  via scripts/arc_parity_oracle.py (zero TCC required).
- Tier 2 (Real-AppKit Invariants): headless real-NSWindow Swift invariant tests
  via build/riarc-layout-tests --suite real-ui-invariants.
- Tier 3 (Live Dual-App): /Applications/Arc.app vs build/Riarc.app interactive
  capture, 60fps motion analysis, and side-by-side PNG contact sheets via
  scripts/arc_parity_live.py (explicitly reports blocked_tcc when TCC is absent).

Subcommands:
  doctor [--open-tcc-settings] [--json]
  oracle [--app ...] [--output ...] [--refresh] [--json]
  run    [--scenario <id>] [--tier 1,2,3] [--live] [--output-dir build/parity-report]
  report [--input build/parity-report/report.json] [--output build/parity-report/summary.md]
"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
from typing import Any, Callable, Sequence

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import arc_parity_live as live
import arc_parity_oracle as oracle
import arc_parity_probe as probe

REPO_ROOT = SCRIPT_DIR.parent
DEFAULT_SCENARIOS_PATH = REPO_ROOT / "tests" / "arc_parity" / "scenarios.json"
DEFAULT_OUTPUT_DIR = REPO_ROOT / "build" / "parity-report"
DEFAULT_LAYOUT_TESTS_BIN = REPO_ROOT / "build" / "riarc-layout-tests"
DEFAULT_REAL_UI_SWIFT = REPO_ROOT / "tests" / "macos" / "RealWindowUIInvariantTests.swift"
DEFAULT_ARC_APP = Path("/Applications/Arc.app")
DEFAULT_RIARC_APP = REPO_ROOT / "build" / "Riarc.app"

REPORT_SCHEMA_VERSION = 1

REQUIRED_SCENARIO_FIELDS = (
    "id",
    "title",
    "surface",
    "oracle_probes",
    "real_ui_test_filter",
    "live_actions",
    "invariants",
)


def _utc_now_iso() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def load_and_validate_scenarios(path: Path = DEFAULT_SCENARIOS_PATH) -> list[dict[str, Any]]:
    """Load and validate the declarative scenario registry."""
    if not path.is_file():
        raise FileNotFoundError(f"Scenario registry not found: {path}")
    payload = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(payload, dict) or not isinstance(payload.get("scenarios"), list):
        raise ValueError(f"Invalid scenario registry format in {path}: expected top-level 'scenarios' list.")

    scenarios: list[dict[str, Any]] = []
    seen_ids: set[str] = set()
    for idx, entry in enumerate(payload["scenarios"]):
        if not isinstance(entry, dict):
            raise ValueError(f"Scenario at index {idx} must be a JSON object.")
        for field in REQUIRED_SCENARIO_FIELDS:
            if field not in entry:
                raise ValueError(f"Scenario at index {idx} is missing required field '{field}'.")
        scenario_id = str(entry["id"]).strip()
        if not scenario_id:
            raise ValueError(f"Scenario at index {idx} has an empty 'id'.")
        if scenario_id in seen_ids:
            raise ValueError(f"Duplicate scenario id '{scenario_id}' in {path}.")
        seen_ids.add(scenario_id)
        live.validate_live_actions(entry["live_actions"])
        scenarios.append(entry)
    return scenarios


def inspect_codesign_status(
    app_path: Path,
    *,
    run_cmd: Callable[..., subprocess.CompletedProcess[str]] = subprocess.run,
) -> dict[str, Any]:
    """Inspect macOS codesign metadata for build/Riarc.app."""
    if not app_path.exists():
        return {
            "exists": False,
            "signed": False,
            "authority": "",
            "identifier": "",
            "team_identifier": "",
            "detail": f"App bundle not found at {app_path}",
        }
    codesign = shutil.which("codesign")
    if not codesign:
        return {
            "exists": True,
            "signed": False,
            "authority": "",
            "identifier": "",
            "team_identifier": "",
            "detail": "codesign tool not found",
        }
    res = run_cmd(
        [codesign, "-dvv", str(app_path)],
        capture_output=True,
        text=True,
        check=False,
    )
    output = (res.stderr or "") + "\n" + (res.stdout or "")
    authority = ""
    identifier = ""
    team_id = ""
    signature_adhoc = False
    for line in output.splitlines():
        if line.startswith("Authority=") and not authority:
            authority = line.split("=", 1)[1].strip()
        elif line.startswith("Identifier="):
            identifier = line.split("=", 1)[1].strip()
        elif line.startswith("TeamIdentifier="):
            team_id = line.split("=", 1)[1].strip()
        elif line.startswith("Signature=adhoc"):
            signature_adhoc = True

    signed = res.returncode == 0
    if not authority and signature_adhoc:
        authority = "adhoc"
    return {
        "exists": True,
        "signed": signed,
        "authority": authority,
        "identifier": identifier,
        "team_identifier": team_id,
        "adhoc": signature_adhoc,
        "detail": "" if signed else output.strip()[:200],
    }


def inspect_layout_tests_binary(
    binary_path: Path = DEFAULT_LAYOUT_TESTS_BIN,
    *,
    run_cmd: Callable[..., subprocess.CompletedProcess[str]] = subprocess.run,
) -> dict[str, Any]:
    """Check whether build/riarc-layout-tests is built and lists real-ui-invariants."""
    if not binary_path.is_file():
        return {
            "ready": False,
            "path": str(binary_path),
            "suites": [],
            "has_real_ui_invariants": False,
            "hint": "Run './scripts/build-client.sh --tests' to build build/riarc-layout-tests.",
        }
    res = run_cmd(
        [str(binary_path), "--list"],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        return {
            "ready": False,
            "path": str(binary_path),
            "suites": [],
            "has_real_ui_invariants": False,
            "hint": (res.stderr or res.stdout or "riarc-layout-tests --list failed").strip()[:200],
        }
    suites = [line.strip() for line in res.stdout.splitlines() if line.strip()]
    has_real = "real-ui-invariants" in suites
    return {
        "ready": has_real,
        "path": str(binary_path),
        "suites": suites,
        "has_real_ui_invariants": has_real,
        "hint": "" if has_real else "Suite 'real-ui-invariants' not registered in binary.",
    }


def run_doctor(
    *,
    arc_app: Path = DEFAULT_ARC_APP,
    riarc_app: Path = DEFAULT_RIARC_APP,
    layout_tests_bin: Path = DEFAULT_LAYOUT_TESTS_BIN,
    scenarios_path: Path = DEFAULT_SCENARIOS_PATH,
    open_tcc_settings_flag: bool = False,
    bridge: probe.MacOSBridge | None = None,
    run_cmd: Callable[..., subprocess.CompletedProcess[str]] = subprocess.run,
) -> dict[str, Any]:
    """Inspect readiness across all 3 parity verification tiers."""
    arc_meta = oracle.read_arc_bundle_metadata(arc_app)
    has_assetutil = oracle._resolve_assetutil_cmd() is not None
    has_nm = shutil.which("nm") is not None
    has_strings = shutil.which("strings") is not None
    has_otool = shutil.which("otool") is not None
    tier1_ready = bool(arc_meta["exists"] and has_assetutil and has_strings)

    tier2_info = inspect_layout_tests_binary(layout_tests_bin, run_cmd=run_cmd)

    tcc = live.preflight_tcc(bridge)
    codesign_info = inspect_codesign_status(riarc_app, run_cmd=run_cmd)
    has_screencapture = shutil.which("screencapture") is not None
    has_ffmpeg = shutil.which("ffmpeg") is not None and shutil.which("ffprobe") is not None
    tier3_ready = bool(tcc.ready and codesign_info["exists"] and has_screencapture)

    opened_urls: list[str] = []
    if open_tcc_settings_flag and tcc.missing_permissions:
        opened_urls = live.open_tcc_settings(tcc.missing_permissions, run_cmd=run_cmd)

    scenario_count = 0
    scenarios_valid = True
    scenarios_error = ""
    try:
        scenario_count = len(load_and_validate_scenarios(scenarios_path))
    except Exception as exc:
        scenarios_valid = False
        scenarios_error = str(exc)

    return {
        "checked_at_utc": _utc_now_iso(),
        "scenarios": {
            "path": str(scenarios_path),
            "valid": scenarios_valid,
            "count": scenario_count,
            "error": scenarios_error,
        },
        "tier1_oracle": {
            "ready": tier1_ready,
            "status": "ready" if tier1_ready else "degraded",
            "arc_app": arc_meta,
            "tools": {
                "assetutil": has_assetutil,
                "nm": has_nm,
                "strings": has_strings,
                "otool": has_otool,
            },
        },
        "tier2_real_ui": {
            "ready": tier2_info["ready"],
            "status": "ready" if tier2_info["ready"] else "not_built",
            "binary": tier2_info["path"],
            "suite_count": len(tier2_info["suites"]),
            "has_real_ui_invariants": tier2_info["has_real_ui_invariants"],
            "hint": tier2_info["hint"],
        },
        "tier3_live": {
            "ready": tier3_ready,
            "status": "ready" if tier3_ready else ("blocked_tcc" if not tcc.ready else "not_ready"),
            "tcc": tcc.to_dict(),
            "riarc_app": {
                "path": str(riarc_app),
                **codesign_info,
            },
            "tools": {
                "screencapture": has_screencapture,
                "ffmpeg_ffprobe": has_ffmpeg,
            },
            "opened_settings_urls": opened_urls,
        },
    }


def format_doctor_table(report: dict[str, Any]) -> str:
    """Format a clean human-readable 3-tier readiness table."""
    t1 = report["tier1_oracle"]
    t2 = report["tier2_real_ui"]
    t3 = report["tier3_live"]
    sc = report["scenarios"]
    arc = t1["arc_app"]
    tcc = t3["tcc"]
    riarc = t3["riarc_app"]

    lines = [
        "RiArc 3-Tier Arc Parity Framework Doctor",
        "========================================",
        f"Scenarios:  {sc['count']} registered ({'valid' if sc['valid'] else 'INVALID: ' + sc['error']})",
        "",
        "Tier | Subsystem               | Status      | Details",
        "-----+-------------------------+-------------+---------------------------------------------",
    ]

    t1_detail = (
        f"Arc {arc['version']} (build {arc['build']})"
        if arc["exists"]
        else f"Missing {arc['app_path']}"
    )
    lines.append(f"  1  | Arc Oracle (zero-TCC)   | {t1['status']:11s} | {t1_detail}")

    t2_detail = (
        f"real-ui-invariants ({t2['suite_count']} suites)"
        if t2["ready"]
        else (t2["hint"] or "build/riarc-layout-tests missing")
    )
    lines.append(f"  2  | Real-AppKit Invariants  | {t2['status']:11s} | {t2_detail}")

    if not tcc["ready"]:
        t3_detail = "Missing TCC: " + ", ".join(tcc["missing_permissions"])
    elif not riarc["exists"]:
        t3_detail = f"Missing {riarc['path']} (run 'make package')"
    else:
        auth = riarc.get("authority") or ("signed" if riarc.get("signed") else "unsigned")
        t3_detail = f"TCC OK; Riarc.app codesign={auth}"
    lines.append(f"  3  | Live Dual-App Observer  | {t3['status']:11s} | {t3_detail}")

    lines.append("")
    lines.append("Tier 3 TCC & Tooling Details:")
    lines.append(f"  Screen Recording: {'GRANTED' if tcc['screen_recording'] else 'MISSING'}")
    lines.append(f"  Accessibility:    {'GRANTED' if tcc['accessibility'] else 'MISSING'}")
    lines.append(
        f"  Riarc.app:        {'present' if riarc['exists'] else 'missing'}"
        + (f" ({riarc.get('authority') or 'unsigned'})" if riarc["exists"] else "")
    )
    lines.append(
        f"  ffmpeg/ffprobe:   {'available' if t3['tools']['ffmpeg_ffprobe'] else 'missing (burst fallback active)'}"
    )

    if tcc["missing_permissions"]:
        lines.append("")
        lines.append("Action Required for Tier 3 Live Dual-App Verification:")
        for item in tcc["remediation"]:
            lines.append(f"  - Enable {item['permission']} in {item['settings_path']}")
        lines.append("  Tip: run 'python3 scripts/arc_parity_suite.py doctor --open-tcc-settings'")
        if t3.get("opened_settings_urls"):
            lines.append(f"  Opened System Settings: {', '.join(t3['opened_settings_urls'])}")

    return "\n".join(lines) + "\n"


def _parse_real_ui_invariant_functions(swift_path: Path) -> set[str]:
    if not swift_path.is_file():
        return set()
    text = swift_path.read_text(encoding="utf-8", errors="ignore")
    return set(re.findall(r"\bstatic\s+func\s+(testInvariant\w+)\s*\(", text))


def run_tier2_for_scenarios(
    scenarios: Sequence[dict[str, Any]],
    *,
    layout_tests_bin: Path = DEFAULT_LAYOUT_TESTS_BIN,
    real_ui_swift_path: Path = DEFAULT_REAL_UI_SWIFT,
    run_cmd: Callable[..., subprocess.CompletedProcess[str]] = subprocess.run,
) -> dict[str, Any]:
    """Execute Tier 2 Real-AppKit invariant suites via build/riarc-layout-tests."""
    bin_info = inspect_layout_tests_binary(layout_tests_bin, run_cmd=run_cmd)
    if not bin_info["ready"]:
        per_scenario = {
            str(sc["id"]): {
                "status": "skipped_missing_binary",
                "suite": str(sc.get("tier2_suite", "real-ui-invariants")),
                "filter": str(sc.get("real_ui_test_filter", "")),
                "message": bin_info["hint"],
            }
            for sc in scenarios
        }
        return {
            "status": "skipped_missing_binary",
            "binary": str(layout_tests_bin),
            "hint": bin_info["hint"],
            "suite_runs": {},
            "per_scenario": per_scenario,
        }

    registered_suites_lower = {s.lower(): s for s in bin_info["suites"]}
    known_invariants = _parse_real_ui_invariant_functions(real_ui_swift_path)

    # Determine unique suites needed for the selected scenarios.
    needed_suites: list[str] = []
    scenario_suite_map: dict[str, str] = {}
    for sc in scenarios:
        sc_id = str(sc["id"])
        raw_filter = str(sc.get("real_ui_test_filter", "")).strip()
        raw_suite = str(sc.get("tier2_suite", "real-ui-invariants")).strip()
        if raw_filter.lower() in registered_suites_lower:
            suite_name = registered_suites_lower[raw_filter.lower()]
        elif raw_suite.lower() in registered_suites_lower:
            suite_name = registered_suites_lower[raw_suite.lower()]
        else:
            suite_name = "real-ui-invariants"
        scenario_suite_map[sc_id] = suite_name
        if suite_name not in needed_suites:
            needed_suites.append(suite_name)

    suite_runs: dict[str, dict[str, Any]] = {}
    for suite_name in needed_suites:
        cmd = [str(layout_tests_bin), "--suite", suite_name]
        t0 = time.monotonic()
        res = run_cmd(cmd, capture_output=True, text=True, check=False)
        elapsed_ms = round((time.monotonic() - t0) * 1000.0, 1)
        suite_runs[suite_name] = {
            "command": cmd,
            "returncode": res.returncode,
            "status": "pass" if res.returncode == 0 else "fail",
            "elapsed_ms": elapsed_ms,
            "stdout_tail": "\n".join((res.stdout or "").splitlines()[-10:]),
            "stderr_tail": "\n".join((res.stderr or "").splitlines()[-10:]),
        }

    per_scenario: dict[str, dict[str, Any]] = {}
    for sc in scenarios:
        sc_id = str(sc["id"])
        suite_name = scenario_suite_map[sc_id]
        raw_filter = str(sc.get("real_ui_test_filter", "")).strip()
        suite_result = suite_runs[suite_name]

        filter_verified = True
        if suite_name == "real-ui-invariants" and raw_filter.startswith("testInvariant") and known_invariants:
            filter_verified = raw_filter in known_invariants

        if suite_result["status"] == "pass" and filter_verified:
            status = "pass"
        elif suite_result["status"] == "pass" and not filter_verified:
            status = "fail"
        else:
            status = "fail"

        per_scenario[sc_id] = {
            "status": status,
            "suite": suite_name,
            "filter": raw_filter,
            "filter_verified_in_suite": filter_verified,
            "elapsed_ms": suite_result["elapsed_ms"],
        }

    overall = "pass" if all(v["status"] == "pass" for v in per_scenario.values()) else "fail"
    return {
        "status": overall,
        "binary": str(layout_tests_bin),
        "suite_runs": suite_runs,
        "per_scenario": per_scenario,
    }


def parse_tiers_arg(tiers_arg: str | None, *, live_flag: bool) -> list[int]:
    """Parse --tier 1,2,3 argument combined with --live."""
    if not tiers_arg:
        tiers = [1, 2]
        if live_flag:
            tiers.append(3)
        return tiers
    parsed: list[int] = []
    for token in tiers_arg.split(","):
        cleaned = token.strip()
        if not cleaned:
            continue
        if cleaned not in ("1", "2", "3"):
            raise ValueError(f"Unsupported tier '{cleaned}': expected comma-separated values from 1,2,3.")
        val = int(cleaned)
        if val not in parsed:
            parsed.append(val)
    if live_flag and 3 not in parsed:
        parsed.append(3)
    return sorted(parsed)


def render_summary_markdown(report: dict[str, Any]) -> str:
    """Render a clean human-readable Markdown summary from a suite report dict."""
    meta = report.get("meta") or {}
    totals = report.get("summary") or {}
    tiers_requested = meta.get("tiers", [])
    lines = [
        "# RiArc 3-Tier Arc Parity Report",
        "",
        f"- Generated (UTC): {meta.get('generated_at_utc', '')}",
        f"- Tiers: {', '.join(str(t) for t in tiers_requested)} (live={'enabled' if meta.get('live') else 'disabled'})",
        f"- Scenarios evaluated: {totals.get('scenarios_total', 0)}",
        f"- Tier 1 Oracle: {totals.get('tier1_status', 'skipped')}",
        f"- Tier 2 Real-AppKit: {totals.get('tier2_status', 'skipped')}",
        f"- Tier 3 Live Dual-App: {totals.get('tier3_status', 'skipped')}",
        "",
        "## Scenario Matrix",
        "",
        "| Scenario | Surface | Tier 1 (Oracle) | Tier 2 (Real-UI) | Tier 3 (Live) | Frame Artifact |",
        "| :--- | :--- | :--- | :--- | :--- | :--- |",
    ]

    for item in report.get("scenarios", []):
        t1 = item.get("tier1") or {}
        t2 = item.get("tier2") or {}
        t3 = item.get("tier3") or {}
        t1_label = t1.get("status", "skipped")
        if "matched_probes" in t1:
            t1_label = f"{t1_label} ({t1['matched_probes']}/{t1['total_probes']})"
        t2_label = t2.get("status", "skipped")
        t3_label = t3.get("status", "skipped")
        if t3.get("comparison") and isinstance(t3["comparison"], dict):
            sim = float(t3["comparison"].get("similarity_score", 0.0)) * 100.0
            t3_label = f"{t3_label} ({sim:.1f}%)"
        frame_path = t3.get("side_by_side_png")
        frame_cell = f"`{Path(frame_path).name}`" if frame_path else "-"
        lines.append(
            f"| `{item['id']}` | {item['surface']} | {t1_label} | {t2_label} | {t3_label} | {frame_cell} |"
        )

    t3_meta = report.get("tier3") or {}
    if t3_meta.get("status") == "blocked_tcc":
        tcc = t3_meta.get("tcc") or {}
        lines.extend(
            [
                "",
                "## Tier 3 Blocked by macOS TCC Permissions",
                "",
                f"Missing permissions: {', '.join(tcc.get('missing_permissions', []))}",
                "",
            ]
        )
        for rem in tcc.get("remediation", []):
            lines.append(f"- {rem['permission']}: {rem['settings_path']}")
        lines.append("- Helper: `python3 scripts/arc_parity_suite.py doctor --open-tcc-settings`")

    return "\n".join(lines) + "\n"


def run_parity_suite(
    *,
    scenarios_path: Path = DEFAULT_SCENARIOS_PATH,
    scenario_ids: Sequence[str] | None = None,
    tiers: Sequence[int] = (1, 2),
    live_enabled: bool = False,
    output_dir: Path = DEFAULT_OUTPUT_DIR,
    arc_app: Path = DEFAULT_ARC_APP,
    riarc_app: Path = DEFAULT_RIARC_APP,
    layout_tests_bin: Path = DEFAULT_LAYOUT_TESTS_BIN,
    real_ui_swift_path: Path = DEFAULT_REAL_UI_SWIFT,
    refresh_oracle: bool = False,
    attach_only: bool = False,
    bridge: probe.MacOSBridge | None = None,
    run_cmd: Callable[..., subprocess.CompletedProcess[str]] = subprocess.run,
    live_runner: Callable[..., dict[str, Any]] | None = None,
) -> dict[str, Any]:
    """Execute selected tiers across selected scenarios and write report.json + summary.md."""
    all_scenarios = load_and_validate_scenarios(scenarios_path)
    if scenario_ids:
        requested = [s.strip() for s in scenario_ids if s.strip()]
        by_id = {sc["id"]: sc for sc in all_scenarios}
        unknown = [s for s in requested if s not in by_id]
        if unknown:
            raise ValueError(
                f"Unknown scenario id(s): {', '.join(unknown)}. "
                f"Available: {', '.join(sorted(by_id.keys()))}"
            )
        selected = [by_id[s] for s in requested]
    else:
        selected = all_scenarios

    output_dir.mkdir(parents=True, exist_ok=True)
    active_tiers = set(tiers)

    # --- Tier 1: Arc Oracle ---
    tier1_report: dict[str, Any] | None = None
    tier1_by_scenario: dict[str, dict[str, Any]] = {}
    if 1 in active_tiers:
        oracle_out = output_dir / "arc-oracle.json"
        tier1_report = oracle.extract_arc_oracle(
            app_path=arc_app,
            scenarios_path=scenarios_path,
            output_path=oracle_out,
            use_cache=not refresh_oracle,
            run_cmd=run_cmd,
        )
        for item in tier1_report.get("scenario_verifications", []):
            tier1_by_scenario[str(item["scenario_id"])] = item
        tier1_status = (
            "missing_arc_app"
            if tier1_report.get("status") != "ok"
            else (
                "pass"
                if all(
                    tier1_by_scenario.get(sc["id"], {}).get("status") == "pass"
                    for sc in selected
                )
                else "fail"
            )
        )
    else:
        tier1_status = "skipped"

    # --- Tier 2: Real-AppKit Invariants ---
    tier2_report: dict[str, Any] | None = None
    if 2 in active_tiers:
        tier2_report = run_tier2_for_scenarios(
            selected,
            layout_tests_bin=layout_tests_bin,
            real_ui_swift_path=real_ui_swift_path,
            run_cmd=run_cmd,
        )
        tier2_status = tier2_report["status"]
    else:
        tier2_status = "skipped"

    # --- Tier 3: Live Dual-App ---
    tier3_by_scenario: dict[str, dict[str, Any]] = {}
    tier3_meta: dict[str, Any] = {"status": "skipped"}
    if 3 in active_tiers and live_enabled:
        active_bridge = bridge or live.LiveMacOSBridge()
        tcc = live.preflight_tcc(active_bridge)
        if not tcc.ready:
            tier3_meta = {
                "status": "blocked_tcc",
                "tcc": tcc.to_dict(),
                "message": (
                    "Tier 3 live comparison blocked by missing macOS TCC permissions: "
                    + ", ".join(tcc.missing_permissions)
                ),
            }
            for sc in selected:
                tier3_by_scenario[sc["id"]] = {
                    "scenario_id": sc["id"],
                    "status": "blocked_tcc",
                    "tcc": tcc.to_dict(),
                    "side_by_side_png": None,
                    "comparison": None,
                }
        else:
            runner = live_runner or live.run_live_scenario
            statuses: list[str] = []
            for sc in selected:
                res = runner(
                    sc,
                    output_dir=output_dir,
                    bridge=active_bridge,
                    riarc_app=riarc_app,
                    attach_only=attach_only,
                )
                tier3_by_scenario[sc["id"]] = res
                statuses.append(str(res.get("status", "fail")))
            if all(s == "pass" for s in statuses):
                overall_t3 = "pass"
            elif any(s.startswith("blocked_") for s in statuses):
                overall_t3 = next(s for s in statuses if s.startswith("blocked_"))
            else:
                overall_t3 = "fail"
            tier3_meta = {"status": overall_t3, "tcc": tcc.to_dict()}
    elif 3 in active_tiers and not live_enabled:
        tier3_meta = {
            "status": "skipped_live_disabled",
            "message": "Pass --live to run Tier 3 live dual-app observation.",
        }
        for sc in selected:
            tier3_by_scenario[sc["id"]] = {"scenario_id": sc["id"], "status": "skipped_live_disabled"}

    scenario_entries: list[dict[str, Any]] = []
    for sc in selected:
        sc_id = str(sc["id"])
        t1_entry = tier1_by_scenario.get(sc_id, {"status": "skipped"})
        t2_entry = (
            tier2_report["per_scenario"].get(sc_id, {"status": "skipped"})
            if tier2_report is not None
            else {"status": "skipped"}
        )
        t3_entry = tier3_by_scenario.get(sc_id, {"status": "skipped"})
        scenario_entries.append(
            {
                "id": sc_id,
                "title": sc["title"],
                "surface": sc["surface"],
                "real_ui_test_filter": sc["real_ui_test_filter"],
                "tier1": t1_entry,
                "tier2": t2_entry,
                "tier3": t3_entry,
            }
        )

    overall_ok = (
        tier1_status in ("pass", "skipped")
        and tier2_status in ("pass", "skipped", "skipped_missing_binary")
        and tier3_meta["status"] in ("pass", "skipped", "skipped_live_disabled")
    )

    report = {
        "schema_version": REPORT_SCHEMA_VERSION,
        "meta": {
            "generated_at_utc": _utc_now_iso(),
            "scenarios_path": str(scenarios_path),
            "output_dir": str(output_dir),
            "tiers": sorted(active_tiers),
            "live": live_enabled,
        },
        "summary": {
            "overall_status": "pass" if overall_ok else "attention_required",
            "scenarios_total": len(scenario_entries),
            "tier1_status": tier1_status,
            "tier2_status": tier2_status,
            "tier3_status": tier3_meta["status"],
        },
        "tier1": {
            "status": tier1_status,
            "arc_bundle": tier1_report.get("arc_bundle") if tier1_report else None,
            "summary": tier1_report.get("summary") if tier1_report else None,
            "cache_path": str(output_dir / "arc-oracle.json") if tier1_report else None,
        },
        "tier2": tier2_report or {"status": "skipped"},
        "tier3": tier3_meta,
        "scenarios": scenario_entries,
    }

    report_json_path = output_dir / "report.json"
    summary_md_path = output_dir / "summary.md"
    report_json_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    summary_md_path.write_text(render_summary_markdown(report), encoding="utf-8")
    return report


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="arc_parity_suite.py",
        description="Unified 3-Tier Arc Observation & Parity Verification Suite.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_doc = sub.add_parser("doctor", help="Check readiness across Tier 1, Tier 2, and Tier 3.")
    p_doc.add_argument("--arc-app", type=Path, default=DEFAULT_ARC_APP)
    p_doc.add_argument("--riarc-app", type=Path, default=DEFAULT_RIARC_APP)
    p_doc.add_argument("--layout-tests-bin", type=Path, default=DEFAULT_LAYOUT_TESTS_BIN)
    p_doc.add_argument("--scenarios", type=Path, default=DEFAULT_SCENARIOS_PATH)
    p_doc.add_argument(
        "--open-tcc-settings",
        action="store_true",
        help="Open macOS System Settings privacy panes for any missing TCC permissions.",
    )
    p_doc.add_argument("--json", action="store_true", help="Output machine-readable JSON.")

    p_ora = sub.add_parser("oracle", help="Run Tier 1 /Applications/Arc.app oracle extraction.")
    p_ora.add_argument("--app", type=Path, default=DEFAULT_ARC_APP)
    p_ora.add_argument("--scenarios", type=Path, default=DEFAULT_SCENARIOS_PATH)
    p_ora.add_argument(
        "--output",
        type=Path,
        default=DEFAULT_OUTPUT_DIR / "arc-oracle.json",
    )
    p_ora.add_argument("--use-cache", action="store_true", help="Reuse valid cached oracle JSON.")
    p_ora.add_argument("--json", action="store_true", help="Output machine-readable JSON.")

    p_run = sub.add_parser("run", help="Run selected parity tiers and write structured reports.")
    p_run.add_argument(
        "--scenario",
        action="append",
        default=[],
        help="Scenario ID (repeatable or comma-separated). Defaults to all scenarios.",
    )
    p_run.add_argument(
        "--tier",
        default=None,
        help="Comma-separated tiers to run (e.g. 1,2 or 1,2,3). Defaults to 1,2 (plus 3 if --live).",
    )
    p_run.add_argument(
        "--live",
        action="store_true",
        help="Enable Tier 3 live dual-app observation against Arc.app and build/Riarc.app.",
    )
    p_run.add_argument(
        "--output-dir",
        type=Path,
        default=DEFAULT_OUTPUT_DIR,
        help=f"Directory for report.json, summary.md, and frames/ (default: {DEFAULT_OUTPUT_DIR}).",
    )
    p_run.add_argument("--scenarios", type=Path, default=DEFAULT_SCENARIOS_PATH)
    p_run.add_argument("--arc-app", type=Path, default=DEFAULT_ARC_APP)
    p_run.add_argument("--riarc-app", type=Path, default=DEFAULT_RIARC_APP)
    p_run.add_argument("--layout-tests-bin", type=Path, default=DEFAULT_LAYOUT_TESTS_BIN)
    p_run.add_argument(
        "--refresh-oracle",
        action="store_true",
        help="Force fresh Tier 1 Arc oracle extraction instead of reusing valid cache.",
    )
    p_run.add_argument(
        "--attach-only",
        action="store_true",
        help="In --live mode, attach to an already-running RiArc window instead of launching an isolated temp profile.",
    )
    p_run.add_argument("--json", action="store_true", help="Print report.json to stdout.")

    p_rep = sub.add_parser("report", help="Render or display an existing parity report.")
    p_rep.add_argument(
        "--input",
        type=Path,
        default=DEFAULT_OUTPUT_DIR / "report.json",
        help="Path to report.json.",
    )
    p_rep.add_argument(
        "--output",
        type=Path,
        default=None,
        help="Optional path to write rendered summary.md.",
    )
    p_rep.add_argument("--json", action="store_true", help="Output raw JSON.")

    return parser


def _expand_scenario_args(raw_args: Sequence[str]) -> list[str]:
    result: list[str] = []
    for item in raw_args:
        for part in item.split(","):
            cleaned = part.strip()
            if cleaned and cleaned not in result:
                result.append(cleaned)
    return result


def main(
    argv: Sequence[str] | None = None,
    *,
    bridge: probe.MacOSBridge | None = None,
    run_cmd: Callable[..., subprocess.CompletedProcess[str]] = subprocess.run,
) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    if args.command == "doctor":
        doc = run_doctor(
            arc_app=args.arc_app,
            riarc_app=args.riarc_app,
            layout_tests_bin=args.layout_tests_bin,
            scenarios_path=args.scenarios,
            open_tcc_settings_flag=args.open_tcc_settings,
            bridge=bridge,
            run_cmd=run_cmd,
        )
        if args.json:
            print(json.dumps(doc, indent=2))
        else:
            print(format_doctor_table(doc), end="")
        return 0

    if args.command == "oracle":
        rep = oracle.extract_arc_oracle(
            app_path=args.app,
            scenarios_path=args.scenarios,
            output_path=args.output,
            use_cache=args.use_cache,
            run_cmd=run_cmd,
        )
        if args.json:
            print(json.dumps(rep, indent=2))
        else:
            print(oracle.format_oracle_summary(rep), end="")
            print(f"Saved oracle cache: {args.output}")
        return 0 if rep.get("status") == "ok" else 1

    if args.command == "run":
        try:
            tiers = parse_tiers_arg(args.tier, live_flag=args.live)
            scenario_ids = _expand_scenario_args(args.scenario)
            rep = run_parity_suite(
                scenarios_path=args.scenarios,
                scenario_ids=scenario_ids or None,
                tiers=tiers,
                live_enabled=args.live,
                output_dir=args.output_dir,
                arc_app=args.arc_app,
                riarc_app=args.riarc_app,
                layout_tests_bin=args.layout_tests_bin,
                refresh_oracle=args.refresh_oracle,
                attach_only=args.attach_only,
                bridge=bridge,
                run_cmd=run_cmd,
            )
        except (ValueError, FileNotFoundError) as exc:
            print(f"Error: {exc}", file=sys.stderr)
            return 2

        if args.json:
            print(json.dumps(rep, indent=2))
        else:
            print(render_summary_markdown(rep), end="")
            print(f"Report JSON: {args.output_dir / 'report.json'}")
            print(f"Summary MD:  {args.output_dir / 'summary.md'}")

        t3_status = rep["summary"]["tier3_status"]
        if t3_status == "blocked_tcc":
            return 2
        return 0 if rep["summary"]["overall_status"] == "pass" else 1

    if args.command == "report":
        if not args.input.is_file():
            print(f"Error: report file not found: {args.input}", file=sys.stderr)
            return 2
        rep = json.loads(args.input.read_text(encoding="utf-8"))
        md = render_summary_markdown(rep)
        if args.output is not None:
            args.output.parent.mkdir(parents=True, exist_ok=True)
            args.output.write_text(md, encoding="utf-8")
        if args.json:
            print(json.dumps(rep, indent=2))
        else:
            print(md, end="")
        return 0

    return 2


if __name__ == "__main__":
    raise SystemExit(main())
