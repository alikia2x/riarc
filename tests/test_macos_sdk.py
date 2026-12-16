"""Deterministic tests for macOS SDK resolution across stale SDKROOT and toolchain switches."""

from __future__ import annotations

import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest


REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "scripts"))
import macos_sdk


def write_fake_sdk(
    sdk_dir: Path,
    version: str,
    *,
    canonical_name: str | None = None,
    use_plist_only: bool = False,
) -> Path:
    sdk_dir.mkdir(parents=True, exist_ok=True)
    payload = {
        "Version": version,
        "CanonicalName": canonical_name or f"macosx{version}",
    }
    if use_plist_only:
        with (sdk_dir / "SDKSettings.plist").open("wb") as handle:
            plistlib.dump(payload, handle)
    else:
        (sdk_dir / "SDKSettings.json").write_text(json.dumps(payload), encoding="utf-8")
    return sdk_dir


class MacOSSDKResolutionTests(unittest.TestCase):
    def test_ignores_stale_and_cross_toolchain_sdkroot_for_active_developer_dir(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            xcode_dev = root / "Xcode.app/Contents/Developer"
            xcode_sdk = write_fake_sdk(
                xcode_dev / "Platforms/MacOSX.platform/Developer/SDKs/MacOSX27.2.sdk",
                "27.2",
            )
            clt_dev = root / "CommandLineTools"
            clt_sdk = write_fake_sdk(clt_dev / "SDKs/MacOSX27.3.sdk", "27.3")

            seen_envs: list[dict[str, str]] = []

            def fake_run(cmd, *, capture_output, text, check, env):
                seen_envs.append(dict(env))
                if cmd == ["xcrun", "--sdk", "macosx", "--show-sdk-path"]:
                    # Mirror macOS xcodebuild failure if caller leaks a mismatched SDKROOT.
                    if "SDKROOT" in env:
                        return subprocess.CompletedProcess(cmd, 1, "", "xcodebuild: error: leaked SDKROOT\n")
                    active = env.get("DEVELOPER_DIR", str(xcode_dev))
                    if active == str(clt_dev):
                        return subprocess.CompletedProcess(cmd, 0, f"{clt_sdk}\n", "")
                    return subprocess.CompletedProcess(cmd, 0, f"{xcode_sdk}\n", "")
                return subprocess.CompletedProcess(cmd, 1, "", "")

            # 1. Xcode active + Command Line Tools SDKROOT exported in shell.
            resolved_xcode = macos_sdk.resolve_macos_sdk(
                env={"SDKROOT": str(clt_sdk), "PATH": "/usr/bin"},
                developer_dir_candidates=[xcode_dev, clt_dev],
                run_cmd=fake_run,
            )
            self.assertEqual(resolved_xcode.path, xcode_sdk)
            self.assertEqual(resolved_xcode.version, "27.2")
            self.assertIsNone(resolved_xcode.developer_dir)
            self.assertNotIn("SDKROOT", seen_envs[-1])

            tool_env_xcode = macos_sdk.build_sdk_env(
                resolved_xcode,
                {"SDKROOT": str(clt_sdk), "PATH": "/usr/bin"},
            )
            self.assertEqual(tool_env_xcode["SDKROOT"], str(xcode_sdk))
            self.assertNotIn("DEVELOPER_DIR", tool_env_xcode)

            # 2. Command Line Tools active + Xcode SDKROOT exported in shell.
            resolved_clt = macos_sdk.resolve_macos_sdk(
                env={"SDKROOT": str(xcode_sdk), "DEVELOPER_DIR": str(clt_dev), "PATH": "/usr/bin"},
                developer_dir_candidates=[xcode_dev, clt_dev],
                run_cmd=fake_run,
            )
            self.assertEqual(resolved_clt.path, clt_sdk)
            self.assertEqual(resolved_clt.version, "27.3")
            self.assertIsNone(resolved_clt.developer_dir)

            tool_env_clt = macos_sdk.build_sdk_env(
                resolved_clt,
                {"SDKROOT": str(xcode_sdk), "DEVELOPER_DIR": str(clt_dev)},
            )
            self.assertEqual(tool_env_clt["SDKROOT"], str(clt_sdk))
            self.assertEqual(tool_env_clt["DEVELOPER_DIR"], str(clt_dev))

            # 3. Nonexistent SDKROOT exported in shell.
            resolved_nonexistent = macos_sdk.resolve_macos_sdk(
                env={"SDKROOT": str(root / "missing/MacOSX.sdk"), "PATH": "/usr/bin"},
                developer_dir_candidates=[xcode_dev, clt_dev],
                run_cmd=fake_run,
            )
            self.assertEqual(resolved_nonexistent.path, xcode_sdk)
            self.assertEqual(resolved_nonexistent.version, "27.2")

    def test_falls_back_across_developer_dirs_skips_broken_symlinks_and_picks_highest_version(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            broken_dev = root / "DeletedXcode.app/Contents/Developer"
            clt_dev = root / "CommandLineTools"
            sdks_dir = clt_dev / "SDKs"
            sdks_dir.mkdir(parents=True)
            # Broken MacOSX.sdk symlink must be skipped cleanly.
            (sdks_dir / "MacOSX.sdk").symlink_to("MacOSX99.0.sdk")
            # Non-macOS SDK must be ignored.
            write_fake_sdk(sdks_dir / "MacOSX99.9.sdk", "99.9", canonical_name="iphoneos99.9")
            # Numeric version sorting must prefer 27.3 over 26.5 and 9.0.
            write_fake_sdk(sdks_dir / "MacOSX9.0.sdk", "9.0")
            write_fake_sdk(sdks_dir / "MacOSX26.5.sdk", "26.5")
            best_sdk = write_fake_sdk(sdks_dir / "MacOSX27.3.sdk", "27.3", use_plist_only=True)

            def failing_xcrun(cmd, *, capture_output, text, check, env):
                return subprocess.CompletedProcess(cmd, 1, "", "xcrun: error: unavailable\n")

            resolved = macos_sdk.resolve_macos_sdk(
                env={
                    "DEVELOPER_DIR": str(broken_dev),
                    "SDKROOT": str(root / "nonexistent/MacOSX.sdk"),
                },
                developer_dir_candidates=[broken_dev, clt_dev],
                run_cmd=failing_xcrun,
            )
            self.assertEqual(resolved.path, best_sdk)
            self.assertEqual(resolved.version, "27.3")
            self.assertEqual(resolved.developer_dir, clt_dev)

            tool_env = macos_sdk.build_sdk_env(
                resolved,
                {"DEVELOPER_DIR": str(broken_dev), "SDKROOT": str(root / "nonexistent/MacOSX.sdk")},
            )
            self.assertEqual(tool_env["SDKROOT"], str(best_sdk))
            self.assertEqual(tool_env["DEVELOPER_DIR"], str(clt_dev))

    def test_emits_clear_actionable_error_when_no_macos_sdk_exists_anywhere(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            missing_sdk = root / "Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
            missing_dev = root / "NoSuchDeveloper"

            def failing_run(cmd, *, capture_output, text, check, env):
                return subprocess.CompletedProcess(cmd, 1, "", "xcrun: error: no developer dir\n")

            with self.assertRaises(macos_sdk.MacOSSDKNotFoundError) as ctx:
                macos_sdk.resolve_macos_sdk(
                    env={"SDKROOT": str(missing_sdk), "DEVELOPER_DIR": str(missing_dev)},
                    developer_dir_candidates=[root / "Xcode.app/Contents/Developer", root / "CLT"],
                    run_cmd=failing_run,
                )

            message = str(ctx.exception)
            self.assertIn("Unable to locate a valid macOS SDK", message)
            self.assertIn(str(missing_sdk), message)
            self.assertIn("xcode-select --install", message)
            self.assertIn("xcode-select -s", message)
            self.assertIn("unset SDKROOT", message)

    def test_build_client_succeeds_with_stale_and_nonexistent_sdkroot(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            repo = root / "repo"
            (repo / "scripts").mkdir(parents=True)
            (repo / "sdk/include").mkdir(parents=True)
            (repo / "client/macos/Core").mkdir(parents=True)
            shutil.copy2(REPO / "scripts/build-client.sh", repo / "scripts/build-client.sh")
            shutil.copy2(REPO / "scripts/macos_sdk.py", repo / "scripts/macos_sdk.py")
            shutil.copy2(REPO / "sdk/include/riarc.h", repo / "sdk/include/riarc.h")
            (repo / "client/macos/Core/Probe.swift").write_text(
                "import AppKit\npublic func riarcSdkProbe() -> Int { 1 }\n",
                encoding="utf-8",
            )

            base_env = dict(os.environ)
            for key in ("RIARC_BUILD_CONFIG", "RIARC_RELEASE", "RIARC_SIGN_MODE", "RIARC_TARGET_ARCH"):
                base_env.pop(key, None)

            script = str(repo / "scripts/build-client.sh")
            for stale_sdkroot in (
                "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk",
                str(root / "nonexistent/MacOSX.sdk"),
            ):
                res = subprocess.run(
                    ["bash", script, "--dylib-only", "--clean"],
                    capture_output=True,
                    text=True,
                    env={**base_env, "SDKROOT": stale_sdkroot},
                )
                self.assertEqual(
                    res.returncode,
                    0,
                    msg=f"build-client.sh failed with SDKROOT={stale_sdkroot}:\n{res.stderr}",
                )
                self.assertNotIn("cannot be located", res.stderr)
                self.assertTrue((repo / "build/libRiarc.dylib").is_file())


if __name__ == "__main__":
    unittest.main()
