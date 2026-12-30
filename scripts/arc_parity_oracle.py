#!/usr/bin/env python3
"""Tier 1 Arc Parity Oracle: zero-TCC bundle, asset catalog, and symbol extractor.

Inspects /Applications/Arc.app (read-only) to extract verified ground-truth
metadata, Assets.car catalogs, linked frameworks, and targeted Swift/ObjC
classes/constants, then evaluates scenario oracle_probes from
tests/arc_parity/scenarios.json.

Produces a cached JSON report at build/parity-report/arc-oracle.json and
degrades gracefully with an explicit status if /Applications/Arc.app is absent.
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
from typing import Any, Callable, Sequence

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_ARC_APP = Path("/Applications/Arc.app")
DEFAULT_SCENARIOS_PATH = REPO_ROOT / "tests" / "arc_parity" / "scenarios.json"
DEFAULT_OUTPUT_PATH = REPO_ROOT / "build" / "parity-report" / "arc-oracle.json"

ORACLE_SCHEMA_VERSION = 1

DEFAULT_CORE_SYMBOL_PROBES: tuple[str, ...] = (
    "FolderIconView",
    "PreviewView",
    "FolderPreviewView",
    "FolderPreviewHostView",
    "SidebarPreviewHoverTracker",
    "TablistOutlineView",
    "PopoverBackgroundView",
    "CommandBar",
    "URLInputter",
    "SidebarPlusButton",
    "SpaceStyleEditor",
    "WindowThemeBackgroundContainerView",
    "CustomInfoPickerHostingView",
    "LittleBrowserWindow",
    "SidebarPagingContainerViewController",
    "PageSwipeController",
    "AlertClient",
    "Ionicon",
)

DEFAULT_CORE_CATALOGS: tuple[str, ...] = (
    "Assets.car",
    "ARCUI_ARCUI.bundle/Contents/Resources/Assets.car",
    "ARC_SidebarPlusButton.bundle/Contents/Resources/Assets.car",
    "ARC_SpaceStyleEditor.bundle/Contents/Resources/Assets.car",
    "ARC_WindowThemeUI.bundle/Contents/Resources/Assets.car",
    "ARC_CommandBar.bundle/Contents/Resources/Assets.car",
    "ARC_URLInputter.bundle/Contents/Resources/Assets.car",
    "ARC_CustomInfoPicker.bundle/Contents/Resources/Assets.car",
    "ARC_LittleBrowser.bundle/Contents/Resources/Assets.car",
)


def _utc_now_iso() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def read_arc_bundle_metadata(app_path: Path) -> dict[str, Any]:
    """Read Info.plist metadata and executable location from an .app bundle."""
    info_plist = app_path / "Contents" / "Info.plist"
    if not app_path.exists() or not info_plist.is_file():
        return {
            "exists": False,
            "app_path": str(app_path),
            "bundle_id": "",
            "version": "",
            "build": "",
            "executable_name": "",
            "executable_path": "",
            "min_macos_version": "",
        }

    with info_plist.open("rb") as handle:
        plist = plistlib.load(handle)

    exe_name = str(plist.get("CFBundleExecutable", ""))
    exe_path = app_path / "Contents" / "MacOS" / exe_name if exe_name else Path("")
    if not exe_path.is_file():
        macos_dir = app_path / "Contents" / "MacOS"
        if macos_dir.is_dir():
            for entry in sorted(macos_dir.iterdir()):
                if entry.is_file():
                    exe_path = entry
                    exe_name = entry.name
                    break

    return {
        "exists": True,
        "app_path": str(app_path),
        "bundle_id": str(plist.get("CFBundleIdentifier", "")),
        "version": str(plist.get("CFBundleShortVersionString", "")),
        "build": str(plist.get("CFBundleVersion", "")),
        "executable_name": exe_name,
        "executable_path": str(exe_path) if exe_path.is_file() else "",
        "min_macos_version": str(plist.get("LSMinimumSystemVersion", "")),
    }


def _resolve_assetutil_cmd() -> list[str] | None:
    xcrun = shutil.which("xcrun")
    if xcrun:
        return [xcrun, "--sdk", "macosx", "assetutil", "--info"]
    assetutil = shutil.which("assetutil") or (
        "/usr/bin/assetutil" if Path("/usr/bin/assetutil").exists() else None
    )
    if assetutil:
        return [assetutil, "--info"]
    return None


def _inspect_single_catalog(
    resources_dir: Path,
    rel_catalog: str,
    assetutil_cmd: list[str],
    run_cmd: Callable[..., subprocess.CompletedProcess[str]],
) -> dict[str, Any]:
    car_path = resources_dir / rel_catalog
    if not car_path.is_file():
        return {
            "catalog": rel_catalog,
            "status": "missing",
            "rendition_count": 0,
            "unique_asset_count": 0,
            "asset_names": [],
            "color_names": [],
            "appearances": [],
            "assets_by_name": {},
        }

    res = run_cmd(
        [*assetutil_cmd, str(car_path)],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0 or not res.stdout.strip():
        return {
            "catalog": rel_catalog,
            "status": "error",
            "error": (res.stderr or res.stdout or "assetutil failed").strip()[:240],
            "rendition_count": 0,
            "unique_asset_count": 0,
            "asset_names": [],
            "color_names": [],
            "appearances": [],
            "assets_by_name": {},
        }

    try:
        entries = json.loads(res.stdout)
    except json.JSONDecodeError as exc:
        return {
            "catalog": rel_catalog,
            "status": "parse_error",
            "error": str(exc),
            "rendition_count": 0,
            "unique_asset_count": 0,
            "asset_names": [],
            "color_names": [],
            "appearances": [],
            "assets_by_name": {},
        }

    assets_by_name: dict[str, dict[str, Any]] = {}
    color_names: set[str] = set()
    appearances: set[str] = set()
    rendition_count = 0

    for entry in entries:
        if not isinstance(entry, dict):
            continue
        name = str(entry.get("Name", "")).strip()
        if not name:
            continue
        rendition_count += 1
        asset_type = str(entry.get("AssetType", ""))
        appearance = str(entry.get("Appearance", ""))
        if appearance:
            appearances.add(appearance)
        if asset_type.lower() == "color" or "Color components" in entry:
            color_names.add(name)

        record = assets_by_name.setdefault(
            name,
            {
                "asset_types": [],
                "scales": [],
                "appearances": [],
                "pixel_sizes": [],
            },
        )
        if asset_type and asset_type not in record["asset_types"]:
            record["asset_types"].append(asset_type)
        scale = entry.get("Scale")
        if scale is not None and scale not in record["scales"]:
            record["scales"].append(scale)
        if appearance and appearance not in record["appearances"]:
            record["appearances"].append(appearance)
        pw = entry.get("PixelWidth")
        ph = entry.get("PixelHeight")
        if isinstance(pw, int) and isinstance(ph, int) and pw > 0 and ph > 0:
            size_label = f"{pw}x{ph}"
            if size_label not in record["pixel_sizes"]:
                record["pixel_sizes"].append(size_label)

    sorted_names = sorted(assets_by_name.keys())
    return {
        "catalog": rel_catalog,
        "status": "ok",
        "rendition_count": rendition_count,
        "unique_asset_count": len(sorted_names),
        "asset_names": sorted_names,
        "color_names": sorted(color_names),
        "appearances": sorted(appearances),
        "assets_by_name": {k: assets_by_name[k] for k in sorted_names},
    }


def _discover_frameworks(
    app_path: Path,
    exe_path: Path,
    run_cmd: Callable[..., subprocess.CompletedProcess[str]],
) -> dict[str, Any]:
    frameworks_dir = app_path / "Contents" / "Frameworks"
    bundled_frameworks: list[str] = []
    if frameworks_dir.is_dir():
        for entry in sorted(frameworks_dir.iterdir()):
            if entry.name.endswith(".framework") or entry.name.endswith(".dylib"):
                bundled_frameworks.append(entry.name)

    linked_libraries: list[str] = []
    otool = shutil.which("otool")
    if otool and exe_path.is_file():
        res = run_cmd([otool, "-L", str(exe_path)], capture_output=True, text=True, check=False)
        if res.returncode == 0:
            for line in res.stdout.splitlines()[1:]:
                stripped = line.strip()
                if not stripped:
                    continue
                lib_path = stripped.split(" (", 1)[0].strip()
                if lib_path:
                    linked_libraries.append(lib_path)

    return {
        "bundled": bundled_frameworks,
        "linked_count": len(linked_libraries),
        "linked_rpath": [lib for lib in linked_libraries if lib.startswith("@rpath/")],
    }


def _collect_binary_index(
    exe_path: Path,
    run_cmd: Callable[..., subprocess.CompletedProcess[str]],
) -> tuple[list[str], list[str], dict[str, Any]]:
    """Run a single nm + strings pass over the Arc executable."""
    tool_status: dict[str, Any] = {"nm": "missing", "strings": "missing"}
    symbols: list[str] = []
    strings_list: list[str] = []

    if not exe_path.is_file():
        return (symbols, strings_list, tool_status)

    nm_bin = shutil.which("nm")
    if nm_bin:
        res = run_cmd([nm_bin, "-j", str(exe_path)], capture_output=True, text=True, check=False)
        if res.returncode == 0:
            symbols = [line.strip() for line in res.stdout.splitlines() if line.strip()]
            tool_status["nm"] = "ok"
        else:
            tool_status["nm"] = "error"

    strings_bin = shutil.which("strings")
    if strings_bin:
        res = run_cmd(
            [strings_bin, "-n", "6", str(exe_path)],
            capture_output=True,
            text=True,
            check=False,
        )
        if res.returncode == 0:
            strings_list = [line.strip() for line in res.stdout.splitlines() if line.strip()]
            tool_status["strings"] = "ok"
        else:
            tool_status["strings"] = "error"

    return (symbols, strings_list, tool_status)


def _match_terms_in_lines(
    lines: Sequence[str],
    terms: Sequence[str],
    *,
    max_samples: int = 8,
) -> dict[str, dict[str, Any]]:
    """Match multiple case-insensitive probe terms against a line corpus in one pass."""
    unique_terms = list(dict.fromkeys(t.strip() for t in terms if t and t.strip()))
    lowered = [(term, term.lower()) for term in unique_terms]
    counts: dict[str, int] = {term: 0 for term in unique_terms}
    samples: dict[str, list[str]] = {term: [] for term in unique_terms}
    seen_samples: dict[str, set[str]] = {term: set() for term in unique_terms}

    for line in lines:
        line_lower = line.lower()
        for term, term_l in lowered:
            if term_l in line_lower:
                counts[term] += 1
                if len(samples[term]) < max_samples and line not in seen_samples[term]:
                    seen_samples[term].add(line)
                    samples[term].append(line[:160])

    return {
        term: {
            "found": counts[term] > 0,
            "match_count": counts[term],
            "samples": samples[term],
        }
        for term in unique_terms
    }


def _demangle_samples(
    samples: Sequence[str],
    run_cmd: Callable[..., subprocess.CompletedProcess[str]],
) -> list[str]:
    if not samples:
        return []
    demangle_bin = shutil.which("swift-demangle")
    if not demangle_bin:
        return list(samples)
    res = run_cmd(
        [demangle_bin, "--compact"],
        input="\n".join(samples) + "\n",
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        return list(samples)
    lines = res.stdout.splitlines()
    return lines if len(lines) == len(samples) else list(samples)


def load_scenarios_file(path: Path) -> list[dict[str, Any]]:
    if not path.is_file():
        return []
    payload = json.loads(path.read_text(encoding="utf-8"))
    scenarios = payload.get("scenarios", [])
    return scenarios if isinstance(scenarios, list) else []


def evaluate_scenario_probes(
    scenarios: Sequence[dict[str, Any]],
    *,
    arc_present: bool,
    symbol_hits: dict[str, dict[str, Any]],
    string_hits: dict[str, dict[str, Any]],
    catalogs: dict[str, dict[str, Any]],
) -> list[dict[str, Any]]:
    """Evaluate oracle_probes for each scenario against extracted Arc ground truth."""
    results: list[dict[str, Any]] = []
    for scenario in scenarios:
        scenario_id = str(scenario.get("id", ""))
        probes = scenario.get("oracle_probes") or {}
        req_symbols = [str(s) for s in probes.get("symbols", [])]
        req_strings = [str(s) for s in probes.get("strings", [])]
        req_assets = probes.get("assets", [])

        if not arc_present:
            results.append(
                {
                    "scenario_id": scenario_id,
                    "status": "skipped_missing_arc",
                    "matched_probes": 0,
                    "total_probes": len(req_symbols)
                    + len(req_strings)
                    + sum(len(a.get("names", [])) for a in req_assets if isinstance(a, dict)),
                    "missing": [],
                    "details": {},
                }
            )
            continue

        missing: list[str] = []
        matched = 0
        total = 0

        symbol_detail: dict[str, Any] = {}
        for sym in req_symbols:
            total += 1
            hit = symbol_hits.get(sym, {"found": False, "match_count": 0, "samples": []})
            # In stripped Swift Mach-O binaries, class names frequently appear in
            # __TEXT,__swift5_typeref / strings even when stripped from nm -j.
            str_fallback = string_hits.get(sym, {"found": False, "match_count": 0, "samples": []})
            found = bool(hit.get("found")) or bool(str_fallback.get("found"))
            source = "nm" if hit.get("found") else ("strings" if str_fallback.get("found") else "none")
            symbol_detail[sym] = {
                "found": found,
                "source": source,
                "nm_matches": int(hit.get("match_count", 0)),
                "string_matches": int(str_fallback.get("match_count", 0)),
                "samples": (hit.get("samples") or str_fallback.get("samples") or [])[:4],
            }
            if found:
                matched += 1
            else:
                missing.append(f"symbol:{sym}")

        string_detail: dict[str, Any] = {}
        for term in req_strings:
            total += 1
            hit = string_hits.get(term, {"found": False, "match_count": 0, "samples": []})
            found = bool(hit.get("found"))
            string_detail[term] = {
                "found": found,
                "match_count": int(hit.get("match_count", 0)),
                "samples": (hit.get("samples") or [])[:4],
            }
            if found:
                matched += 1
            else:
                missing.append(f"string:{term}")

        asset_detail: list[dict[str, Any]] = []
        for asset_group in req_assets:
            if not isinstance(asset_group, dict):
                continue
            rel_catalog = str(asset_group.get("catalog", ""))
            cat_info = catalogs.get(rel_catalog)
            available_names = set(cat_info.get("asset_names", [])) if cat_info else set()
            group_hits: dict[str, bool] = {}
            for name in asset_group.get("names", []):
                total += 1
                name_str = str(name)
                found = name_str in available_names
                group_hits[name_str] = found
                if found:
                    matched += 1
                else:
                    missing.append(f"asset:{rel_catalog}:{name_str}")
            asset_detail.append(
                {
                    "catalog": rel_catalog,
                    "catalog_status": cat_info.get("status", "not_scanned") if cat_info else "not_scanned",
                    "assets": group_hits,
                }
            )

        if total == 0:
            status = "pass"
        elif matched == total:
            status = "pass"
        elif matched > 0:
            status = "partial"
        else:
            status = "fail"

        results.append(
            {
                "scenario_id": scenario_id,
                "status": status,
                "matched_probes": matched,
                "total_probes": total,
                "missing": missing,
                "details": {
                    "symbols": symbol_detail,
                    "strings": string_detail,
                    "assets": asset_detail,
                },
            }
        )
    return results


def load_cached_oracle(cache_path: Path, app_path: Path) -> dict[str, Any] | None:
    """Return cached oracle JSON if it matches the currently installed Arc build."""
    if not cache_path.is_file():
        return None
    try:
        cached = json.loads(cache_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    if not isinstance(cached, dict):
        return None
    if cached.get("schema_version") != ORACLE_SCHEMA_VERSION:
        return None

    meta = read_arc_bundle_metadata(app_path)
    if not meta["exists"]:
        return None
    cached_arc = cached.get("arc_bundle") or {}
    if (
        cached.get("status") == "ok"
        and cached_arc.get("app_path") == meta["app_path"]
        and cached_arc.get("version") == meta["version"]
        and cached_arc.get("build") == meta["build"]
    ):
        return cached
    return None


def extract_arc_oracle(
    *,
    app_path: Path = DEFAULT_ARC_APP,
    scenarios_path: Path | None = DEFAULT_SCENARIOS_PATH,
    output_path: Path | None = DEFAULT_OUTPUT_PATH,
    use_cache: bool = False,
    run_cmd: Callable[..., subprocess.CompletedProcess[str]] = subprocess.run,
) -> dict[str, Any]:
    """Extract Tier 1 ground truth from /Applications/Arc.app and write cache JSON."""
    if use_cache and output_path is not None:
        cached = load_cached_oracle(output_path, app_path)
        if cached is not None:
            return {**cached, "from_cache": True}

    scenarios = load_scenarios_file(scenarios_path) if scenarios_path else []
    meta = read_arc_bundle_metadata(app_path)

    if not meta["exists"]:
        scenario_results = evaluate_scenario_probes(
            scenarios,
            arc_present=False,
            symbol_hits={},
            string_hits={},
            catalogs={},
        )
        report: dict[str, Any] = {
            "schema_version": ORACLE_SCHEMA_VERSION,
            "extracted_at_utc": _utc_now_iso(),
            "from_cache": False,
            "status": "missing_arc_app",
            "message": (
                f"Arc application bundle not found at {app_path}. "
                "Install Arc.app in /Applications or pass --app <path> to enable Tier 1 oracle verification."
            ),
            "arc_bundle": meta,
            "tools": {},
            "frameworks": {"bundled": [], "linked_count": 0, "linked_rpath": []},
            "catalog_inventory": {"total_car_files": 0, "inspected_count": 0, "catalogs": {}},
            "core_probes": {},
            "scenario_verifications": scenario_results,
            "summary": {
                "arc_installed": False,
                "catalogs_inspected": 0,
                "total_unique_assets": 0,
                "core_probes_found": 0,
                "core_probes_total": len(DEFAULT_CORE_SYMBOL_PROBES),
                "scenarios_passed": 0,
                "scenarios_total": len(scenario_results),
            },
        }
        if output_path is not None:
            output_path.parent.mkdir(parents=True, exist_ok=True)
            output_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        return report

    resources_dir = app_path / "Contents" / "Resources"
    all_car_rel: list[str] = []
    if resources_dir.is_dir():
        for root, _dirs, files in os.walk(resources_dir):
            if "Assets.car" in files:
                rel = str((Path(root) / "Assets.car").relative_to(resources_dir))
                all_car_rel.append(rel)
    all_car_rel.sort()

    # Collect target catalogs: default core + any explicitly referenced in scenarios.json.
    target_catalogs: list[str] = list(DEFAULT_CORE_CATALOGS)
    for scenario in scenarios:
        for asset_group in (scenario.get("oracle_probes") or {}).get("assets", []):
            if isinstance(asset_group, dict):
                cat = str(asset_group.get("catalog", "")).strip()
                if cat and cat not in target_catalogs:
                    target_catalogs.append(cat)

    assetutil_cmd = _resolve_assetutil_cmd()
    catalogs_map: dict[str, dict[str, Any]] = {}
    if assetutil_cmd and target_catalogs:
        max_workers = min(8, len(target_catalogs))
        with ThreadPoolExecutor(max_workers=max_workers) as pool:
            futures = [
                pool.submit(_inspect_single_catalog, resources_dir, rel_cat, assetutil_cmd, run_cmd)
                for rel_cat in target_catalogs
            ]
            for fut in futures:
                cat_result = fut.result()
                catalogs_map[cat_result["catalog"]] = cat_result

    exe_path = Path(meta["executable_path"]) if meta["executable_path"] else Path("")
    frameworks = _discover_frameworks(app_path, exe_path, run_cmd)
    nm_lines, string_lines, binary_tools = _collect_binary_index(exe_path, run_cmd)

    # Collect every symbol & string probe term across default core probes and scenarios.
    all_symbol_terms: list[str] = list(DEFAULT_CORE_SYMBOL_PROBES)
    all_string_terms: list[str] = list(DEFAULT_CORE_SYMBOL_PROBES)
    for scenario in scenarios:
        probes = scenario.get("oracle_probes") or {}
        for sym in probes.get("symbols", []):
            sym_s = str(sym)
            if sym_s not in all_symbol_terms:
                all_symbol_terms.append(sym_s)
            if sym_s not in all_string_terms:
                all_string_terms.append(sym_s)
        for term in probes.get("strings", []):
            term_s = str(term)
            if term_s not in all_string_terms:
                all_string_terms.append(term_s)

    nm_hits = _match_terms_in_lines(nm_lines, all_symbol_terms)
    string_hits = _match_terms_in_lines(string_lines, all_string_terms)

    # Demangle top nm hits for core probes for human readability.
    core_probes: dict[str, Any] = {}
    for term in DEFAULT_CORE_SYMBOL_PROBES:
        nm_h = nm_hits.get(term, {"found": False, "match_count": 0, "samples": []})
        str_h = string_hits.get(term, {"found": False, "match_count": 0, "samples": []})
        demangled = _demangle_samples(nm_h["samples"][:4], run_cmd) if nm_h["samples"] else []
        core_probes[term] = {
            "found": bool(nm_h["found"] or str_h["found"]),
            "nm_matches": nm_h["match_count"],
            "string_matches": str_h["match_count"],
            "demangled_samples": demangled,
            "string_samples": str_h["samples"][:4],
        }

    scenario_verifications = evaluate_scenario_probes(
        scenarios,
        arc_present=True,
        symbol_hits=nm_hits,
        string_hits=string_hits,
        catalogs=catalogs_map,
    )

    total_unique_assets = sum(
        cat.get("unique_asset_count", 0)
        for cat in catalogs_map.values()
        if cat.get("status") == "ok"
    )
    core_found = sum(1 for item in core_probes.values() if item["found"])
    scenarios_passed = sum(1 for item in scenario_verifications if item["status"] == "pass")

    report = {
        "schema_version": ORACLE_SCHEMA_VERSION,
        "extracted_at_utc": _utc_now_iso(),
        "from_cache": False,
        "status": "ok",
        "arc_bundle": meta,
        "tools": {
            "assetutil": "ok" if assetutil_cmd else "missing",
            "otool": "ok" if shutil.which("otool") else "missing",
            **binary_tools,
        },
        "frameworks": frameworks,
        "catalog_inventory": {
            "total_car_files": len(all_car_rel),
            "inspected_count": len(catalogs_map),
            "all_car_files": all_car_rel,
            "catalogs": catalogs_map,
        },
        "core_probes": core_probes,
        "scenario_verifications": scenario_verifications,
        "summary": {
            "arc_installed": True,
            "arc_version": meta["version"],
            "arc_build": meta["build"],
            "total_car_files": len(all_car_rel),
            "catalogs_inspected": len(catalogs_map),
            "total_unique_assets": total_unique_assets,
            "bundled_frameworks": len(frameworks["bundled"]),
            "core_probes_found": core_found,
            "core_probes_total": len(core_probes),
            "scenarios_passed": scenarios_passed,
            "scenarios_total": len(scenario_verifications),
        },
    }

    if output_path is not None:
        output_path.parent.mkdir(parents=True, exist_ok=True)
        output_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    return report


def format_oracle_summary(report: dict[str, Any]) -> str:
    """Format a compact human-readable summary of a Tier 1 Arc oracle report."""
    status = report.get("status", "unknown")
    arc = report.get("arc_bundle") or {}
    summary = report.get("summary") or {}
    lines = [
        "Tier 1 Arc Oracle Summary",
        "-------------------------",
        f"Status:       {status}" + (" (cached)" if report.get("from_cache") else ""),
        f"App Bundle:   {arc.get('app_path', '')}",
    ]
    if status != "ok":
        if report.get("message"):
            lines.append(f"Detail:       {report['message']}")
        return "\n".join(lines) + "\n"

    lines.extend(
        [
            f"Arc Version:  {arc.get('version', '')} (build {arc.get('build', '')})",
            f"Frameworks:   {summary.get('bundled_frameworks', 0)} bundled",
            f"Assets.car:   {summary.get('catalogs_inspected', 0)} inspected / "
            f"{summary.get('total_car_files', 0)} total ({summary.get('total_unique_assets', 0)} unique assets)",
            f"Core Probes:  {summary.get('core_probes_found', 0)}/{summary.get('core_probes_total', 0)} verified",
            f"Scenarios:    {summary.get('scenarios_passed', 0)}/{summary.get('scenarios_total', 0)} passed",
        ]
    )

    verifications = report.get("scenario_verifications") or []
    if verifications:
        lines.append("")
        lines.append("Scenario Probe Verification:")
        for item in verifications:
            badge = item["status"].upper()
            matched = item["matched_probes"]
            total = item["total_probes"]
            line = f"  [{badge:7s}] {item['scenario_id']:30s} ({matched}/{total})"
            if item.get("missing"):
                line += f"  missing: {', '.join(item['missing'][:3])}"
            lines.append(line)
    return "\n".join(lines) + "\n"


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="arc_parity_oracle.py",
        description="Tier 1 zero-TCC /Applications/Arc.app oracle extractor.",
    )
    parser.add_argument(
        "--app",
        type=Path,
        default=DEFAULT_ARC_APP,
        help=f"Path to Arc.app bundle (default: {DEFAULT_ARC_APP}).",
    )
    parser.add_argument(
        "--scenarios",
        type=Path,
        default=DEFAULT_SCENARIOS_PATH,
        help=f"Path to scenarios.json registry (default: {DEFAULT_SCENARIOS_PATH}).",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=DEFAULT_OUTPUT_PATH,
        help=f"Path to write arc-oracle.json cache (default: {DEFAULT_OUTPUT_PATH}).",
    )
    parser.add_argument(
        "--use-cache",
        action="store_true",
        help="Reuse existing arc-oracle.json if Arc version and build match.",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Print full JSON report to stdout instead of text summary.",
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    report = extract_arc_oracle(
        app_path=args.app,
        scenarios_path=args.scenarios,
        output_path=args.output,
        use_cache=args.use_cache,
    )
    if args.json:
        print(json.dumps(report, indent=2))
    else:
        print(format_oracle_summary(report), end="")
        print(f"Saved oracle cache: {args.output}")
    return 0 if report.get("status") == "ok" else 1


if __name__ == "__main__":
    raise SystemExit(main())
