#!/usr/bin/env python3
"""Apply the reviewed, exact M155 browser-host integration points."""

import argparse
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
HOOK_HEADER = "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"
SDK_BUILD = '''# Integration alias. The adapter sources are compiled in //chrome/browser:core
# to avoid a browser -> SDK -> browser dependency cycle. See sdk/README.md.
group("riarc") {
  deps = [ "//chrome" ]
}
'''


def exact_replace(path: Path, old: str, new: str, description: str) -> None:
    text = path.read_text()
    if text.count(new) == 1:
        return
    count = text.count(old)
    if count == 1:
        path.write_text(text.replace(old, new, 1))
    else:
        raise SystemExit(f"error: {description}: expected one untouched anchor or one applied replacement, found {count}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--version", default="155.0.8059.84")
    args = parser.parse_args()
    source = args.source.resolve()
    if args.version not in ("155.0.8059.79", "155.0.8059.84"):
        parser.error(f"the reviewed exact-anchor integration currently supports M155 pins, not {args.version}")
    for rel in ("chrome/browser/chrome_browser_main.cc", "chrome/browser/BUILD.gn",
                "chrome/browser/app_controller_mac.mm"):
        if not (source / rel).is_file():
            parser.error(f"missing Chromium source file: {rel}")
    sdk_dir = source / "riarc/sdk/chromium"
    for filename in ("ri_sdk.mm", "ri_chrome_main_extra_parts.h", "ri_chrome_main_extra_parts.mm",
                     "ri_application_events.h", "ri_application_events.mm"):
        if not (sdk_dir / filename).is_file():
            parser.error(f"SDK overlay is incomplete: missing riarc/sdk/chromium/{filename}")

    main = source / "chrome/browser/chrome_browser_main.cc"
    legacy_main_include = (
        '#include "build/build_config.h"\n\n#if BUILDFLAG(IS_MAC)\n'
        '#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"\n'
        '#endif  // BUILDFLAG(IS_MAC)\n'
    )
    main_include = legacy_main_include.replace(
        '#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"\n',
        '#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"\n'
        '#include "riarc/sdk/chromium/ri_application_events.h"\n',
    )
    exact_replace(
        main,
        legacy_main_include if legacy_main_include in main.read_text()
        else '#include "build/build_config.h"\n',
        main_include,
        "mac SDK header include",
    )
    exact_replace(
        main,
        '  main_parts->AddParts(std::make_unique<ChromeBrowserMainExtraPartsMac>());\n',
        '  main_parts->AddParts(std::make_unique<ChromeBrowserMainExtraPartsMac>());\n'
        '  main_parts->AddParts(riarc::CreateBrowserMainExtraParts());\n',
        "Mac extra-parts registration",
    )
    exact_replace(
        main,
        '  StartupProfilePathInfo startup_profile_path_info =\n'
        '      GetStartupProfilePath(current_directory, command_line,\n',
        '#if BUILDFLAG(IS_MAC)\n'
        '  if (riarc::HandleApplicationSingletonCommand(command_line, current_directory))\n'
        '    return;\n'
        '#endif  // BUILDFLAG(IS_MAC)\n\n'
        '  StartupProfilePathInfo startup_profile_path_info =\n'
        '      GetStartupProfilePath(current_directory, command_line,\n',
        "singleton launch forwarding before profile selection",
    )
    app_controller = source / "chrome/browser/app_controller_mac.mm"
    exact_replace(
        app_controller,
        '#import "chrome/browser/app_controller_mac.h"\n',
        '#import "chrome/browser/app_controller_mac.h"\n'
        '#include "riarc/sdk/chromium/ri_application_events.h"\n',
        "AppController application-event header",
    )
    exact_replace(
        app_controller,
        '- (void)openStartupTabsReplacingNTP:(StartupTabs)tabs {\n',
        '- (void)openStartupTabsReplacingNTP:(StartupTabs)tabs {\n'
        '  if (riarc::HandleApplicationOpenTabs(tabs))\n'
        '    return;\n',
        "AppController URL forwarding",
    )
    exact_replace(
        app_controller,
        '  // Handle the case where we\'re dispatching a command from a sender that\'s in a\n',
        '  if (riarc::HandleApplicationCommand(static_cast<int>([sender tag])))\n'
        '    return;\n\n'
        '  // Handle the case where we\'re dispatching a command from a sender that\'s in a\n',
        "AppController Chrome command forwarding",
    )
    exact_replace(
        app_controller,
        '  // Bring all browser windows to the front. Specifically, this brings them in\n',
        '  if (riarc::HandleApplicationReopen())\n'
        '    return NO;\n\n'
        '  // Bring all browser windows to the front. Specifically, this brings them in\n',
        "AppController Dock reopen forwarding",
    )

    build_gn = source / "chrome/browser/BUILD.gn"
    text = build_gn.read_text()
    source_set_marker = 'source_set("core") {\n'
    if text.count(source_set_marker) != 1:
        raise SystemExit("error: expected exactly one source_set(\"core\") target")
    target_start = text.index(source_set_marker) + len(source_set_marker)
    dep_marker = "  deps = [\n"
    dep_start = text.find(dep_marker, target_start)
    next_target = text.find("\nsource_set(", target_start)
    if dep_start < 0 or (next_target >= 0 and dep_start > next_target):
        raise SystemExit("error: core source_set deps anchor changed; refusing a fuzzy edit")
    dep_end = text.find("\n  ]\n", dep_start)
    if dep_end < 0 or (next_target >= 0 and dep_end > next_target):
        raise SystemExit("error: core source_set dependency list changed; refusing a fuzzy edit")
    # gfx/image sources belong to //ui/gfx; there is no separate image target.
    core_end = next_target if next_target >= 0 else len(text)
    core_deps = text[dep_start:core_end].replace('    "//ui/gfx/image",\n', '')
    text = text[:dep_start] + core_deps + text[core_end:]
    dep_entries = core_deps
    has_profile = '"//chrome/browser/profiles:profile"' in dep_entries
    has_keep_alive = '"//components/keep_alive_registry"' in dep_entries
    has_url_formatter = '"//components/url_formatter"' in dep_entries
    deps_add = ""
    for dependency in ("//chrome/browser/favicon", "//components/favicon/content",
                       "//components/favicon/core", "//ui/gfx", "//ui/gfx/codec"):
        if f'"{dependency}"' not in dep_entries:
            deps_add += f'    "{dependency}",\n'
    if not has_profile:
        deps_add += '    "//chrome/browser/profiles:profile",\n'
    if not has_keep_alive:
        deps_add += '    "//components/keep_alive_registry",\n'
    if not has_url_formatter:
        deps_add += '    "//components/url_formatter",\n'
    if deps_add:
        text = text[:dep_start + len(dep_marker)] + deps_add + text[dep_start + len(dep_marker):]
    dep_start = text.find(dep_marker, target_start)
    dep_end = text.find("\n  ]\n", dep_start)
    if dep_end < 0:
        raise SystemExit("error: core source_set dependency list changed during patch")

    legacy_source_add = (
        '  if (is_mac) {\n'
        '    sources += [\n'
        '      "//riarc/sdk/chromium/ri_sdk.mm",\n'
        '      "//riarc/sdk/chromium/ri_chrome_main_extra_parts.mm",\n'
        '    ]\n'
        '  }\n'
    )
    source_add = legacy_source_add.replace(
        '      "//riarc/sdk/chromium/ri_chrome_main_extra_parts.mm",\n',
        '      "//riarc/sdk/chromium/ri_chrome_main_extra_parts.mm",\n'
        '      "//riarc/sdk/chromium/ri_application_events.mm",\n',
    )
    if text.count(source_add) == 0 and text.count(legacy_source_add) == 1:
        text = text.replace(legacy_source_add, source_add, 1)
    if text.count(source_add) > 1:
        raise SystemExit("error: duplicate Riarc source entries in BUILD.gn")
    if text.count(source_add) == 0:
        # Put Mac-only Objective-C++ sources in :core. The `:browser` target
        # is dependency-only and explicitly clears sources at its end.
        text = text[:dep_end + len("\n  ]\n")] + source_add + text[dep_end + len("\n  ]\n"):]

    if build_gn.read_text() != text:
        build_gn.write_text(text)

    sdk_build = sdk_dir / "BUILD.gn"
    if sdk_build.exists() and sdk_build.read_text() != SDK_BUILD:
        raise SystemExit("error: riarc/sdk/chromium/BUILD.gn exists with different contents")
    if not sdk_build.exists():
        sdk_build.write_text(SDK_BUILD)
    print(f"Applied reviewed Chromium hooks for {args.version} in {source}")


if __name__ == "__main__":
    main()
