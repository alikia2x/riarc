"""Regression checks for canonical engine validation and idempotent SDK hooks."""

from contextlib import redirect_stdout
import importlib.util
import io
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch


REPO = Path(__file__).resolve().parents[1]


def load_script(name):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), REPO / "scripts" / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class EngineWorkflowTests(unittest.TestCase):
    def test_incremental_verification_requires_an_engine_build(self):
        result = subprocess.run(["bash", str(REPO / "scripts/build-sdk.sh"),
                                 "--client-only", "--verify-incremental"],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)
        self.assertIn("requires an engine build", result.stderr)

    def test_source_validation_accepts_canonical_symlink_and_external_source(self):
        module = load_script("verify-source")
        version = module.PINS["default"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            repo = root / "repo"
            canonical = repo / "engine/versions" / version / "src"
            external = root / "external/src"
            for source in (canonical, external):
                self.write_source(source, module, version)
            (repo / "engine/current").symlink_to(canonical.parent, target_is_directory=True)
            for source in (repo / "engine/current/src", external):
                with patch.object(module, "REPO", repo), patch("sys.argv", ["verify-source", str(source)]):
                    with redirect_stdout(io.StringIO()):
                        module.main()

    def test_source_validation_rejects_unmanaged_checkout_path_and_wrong_pin(self):
        module = load_script("verify-source")
        version = module.PINS["default"]
        with tempfile.TemporaryDirectory() as directory:
            repo = Path(directory) / "repo"
            source = repo / "src"
            self.write_source(source, module, version)
            with patch.object(module, "REPO", repo), patch("sys.argv", ["verify-source", str(source)]):
                with self.assertRaisesRegex(SystemExit, "engine/versions"):
                    module.main()
            source = repo / "engine/versions" / version / "src"
            self.write_source(source, module, version)
            marker = source / ".riarc-source.json"
            metadata = json.loads(marker.read_text())
            metadata["sourceArchiveSha256"] = "wrong"
            marker.write_text(json.dumps(metadata))
            with patch.object(module, "REPO", repo), patch("sys.argv", ["verify-source", str(source)]):
                with self.assertRaisesRegex(SystemExit, "SHA256"):
                    module.main()

    @staticmethod
    def write_source(source, module, version):
        (source / "chrome").mkdir(parents=True)
        (source / "chrome/VERSION").write_text("\n".join(
            f"{key}={value}" for key, value in zip(("MAJOR", "MINOR", "BUILD", "PATCH"), version.split("."))))
        pin = module.PINS["versions"][version]
        (source / ".riarc-source.json").write_text(json.dumps({
            "version": version, "commit": pin["commit"],
            "sourceArchiveSha256": pin["sourceArchiveSha256"],
        }))

    def test_reviewed_patches_apply_once_and_fail_closed(self):
        module = load_script("verify-source")
        version = module.PINS["default"]
        with tempfile.TemporaryDirectory() as directory:
            repo = Path(directory) / "repo"
            self.copy_pipeline(repo)
            source = repo / "engine/versions" / version / "src"
            self.write_source(source, module, version)
            (source / "probe.txt").write_text("alpha\n")
            patch_dir = repo / "patches/chromium" / version
            patch_dir.mkdir(parents=True, exist_ok=True)
            probe = patch_dir / "0001-probe.patch"
            probe.write_text("--- a/probe.txt\n+++ b/probe.txt\n@@ -1 +1 @@\n-alpha\n+beta\n")
            script = repo / "scripts/apply-patches.sh"

            result = subprocess.run(["bash", str(script), "--source", str(source)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((source / "probe.txt").read_text(), "beta\n")
            record = json.loads((source / ".riarc-patches.json").read_text())
            self.assertEqual([entry["name"] for entry in record["patches"]], ["0001-probe.patch"])

            before = (source / "probe.txt").stat().st_mtime_ns
            result = subprocess.run(["bash", str(script), "--source", str(source)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((source / "probe.txt").stat().st_mtime_ns, before)

            probe.write_text("--- a/probe.txt\n+++ b/probe.txt\n@@ -1 +1 @@\n-gamma\n+delta\n")
            result = subprocess.run(["bash", str(script), "--source", str(source)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 1)
            self.assertIn("no longer applies", result.stderr)
            self.assertEqual((source / "probe.txt").read_text(), "beta\n")

    def test_patches_require_a_reviewed_patch_set(self):
        module = load_script("verify-source")
        version = module.PINS["default"]
        with tempfile.TemporaryDirectory() as directory:
            repo = Path(directory) / "repo"
            self.copy_pipeline(repo)
            source = repo / "engine/versions" / version / "src"
            self.write_source(source, module, version)
            result = subprocess.run(["bash", str(repo / "scripts/apply-patches.sh"),
                                     "--source", str(source)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 2)
            self.assertIn("No reviewed Chromium patches exist", result.stderr)

    def test_hermetic_sdk_replaces_symlink_and_pins_metadata(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            bin_dir = root / "bin"
            bin_dir.mkdir()
            sys_sdk = root / "Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX28.0.sdk"
            (sys_sdk / "System/Library/CoreServices").mkdir(parents=True)
            (sys_sdk / "SDKSettings.json").write_text(json.dumps({"Version": "28.0"}))
            with (sys_sdk / "System/Library/CoreServices/SystemVersion.plist").open("wb") as handle:
                import plistlib
                plistlib.dump({"ProductBuildVersion": "28A10"}, handle)

            state_file = root / "xcode_state.txt"
            state_file.write_text("28.0\n28A10\n28A10\n")
            (bin_dir / "xcrun").write_text(f"#!/usr/bin/env bash\n"
                                           f"if [[ \"$*\" == *\"--show-sdk-path\"* ]]; then echo {sys_sdk}; "
                                           f"elif [[ \"$*\" == *\"--show-sdk-platform-path\"* ]]; then echo {root}/Xcode.app/Contents/Developer/Platforms/MacOSX.platform; fi\n")
            (bin_dir / "xcodebuild").write_text(f"#!/usr/bin/env bash\n"
                                                f"read -r v < {state_file}\n"
                                                f"b=$(sed -n '2p' {state_file})\n"
                                                f"echo \"Xcode $v\"\necho \"Build version $b\"\n")
            (bin_dir / "xcode-select").write_text(f"#!/usr/bin/env bash\necho {root}/Xcode.app/Contents/Developer\n")
            (bin_dir / "sw_vers").write_text(f"#!/usr/bin/env bash\nsed -n '3p' {state_file}\n")
            for tool in ("xcrun", "xcodebuild", "xcode-select", "sw_vers"):
                (bin_dir / tool).chmod(0o755)

            sdk_root = root / "engine/sdk"
            (sdk_root / "MacOSX27.sdk").mkdir(parents=True)
            target = sdk_root / "MacOSX.sdk"
            target.symlink_to("MacOSX27.sdk")

            env = dict(**__import__("os").environ)
            env["PATH"] = f"{bin_dir}:{env['PATH']}"
            result = subprocess.run(
                ["bash", str(REPO / "scripts/ensure-hermetic-sdk.sh"), "--target", str(target)],
                capture_output=True, text=True, env=env,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse(target.is_symlink())
            self.assertTrue((target / "SDKSettings.json").is_file())
            metadata = json.loads((sdk_root / "riarc-sdk-metadata.json").read_text())
            self.assertEqual(metadata["sdkVersion"], "28.0")
            self.assertEqual(metadata["xcodeBuild"], "28A10")

            # Subsequent Xcode upgrades must not alter the pinned metadata or re-sync.
            state_file.write_text("29.0\n29B99\n29B99\n")
            second = subprocess.run(
                ["bash", str(REPO / "scripts/ensure-hermetic-sdk.sh"), "--target", str(target)],
                capture_output=True, text=True, env=env,
            )
            self.assertEqual(second.returncode, 0, second.stderr)
            metadata_after = json.loads((sdk_root / "riarc-sdk-metadata.json").read_text())
            self.assertEqual(metadata_after["xcodeBuild"], "28A10")

    def test_release_signing_requires_explicit_developer_id_identity(self):
        script = str(REPO / "scripts/package-app.sh")
        base_env = dict(__import__("os").environ)
        base_env.pop("RIARC_CODESIGN_IDENTITY", None)
        base_env.pop("RIARC_SIGN_MODE", None)
        base_env.pop("RIARC_RELEASE", None)

        missing = subprocess.run(
            ["bash", script],
            capture_output=True, text=True,
            env={**base_env, "RIARC_SIGN_MODE": "release"},
        )
        self.assertEqual(missing.returncode, 2)
        self.assertIn("RIARC_CODESIGN_IDENTITY", missing.stderr)

        adhoc = subprocess.run(
            ["bash", script],
            capture_output=True, text=True,
            env={**base_env, "RIARC_RELEASE": "1", "RIARC_CODESIGN_IDENTITY": "-"},
        )
        self.assertEqual(adhoc.returncode, 2)
        self.assertIn("Developer ID Application", adhoc.stderr)

        invalid_mode = subprocess.run(
            ["bash", script],
            capture_output=True, text=True,
            env={**base_env, "RIARC_SIGN_MODE": "invalid"},
        )
        self.assertEqual(invalid_mode.returncode, 2)
        self.assertIn("Unknown RIARC_SIGN_MODE", invalid_mode.stderr)

        # Fake security tool returning only an Apple Development certificate:
        # release mode must reject non-Developer ID identities and never fall back.
        with tempfile.TemporaryDirectory() as directory:
            bin_dir = Path(directory) / "bin"
            bin_dir.mkdir()
            (bin_dir / "security").write_text(
                "#!/usr/bin/env bash\n"
                "echo '  1) AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA \"Apple Development: test@example.com (TEAM123456)\"'\n"
                "echo '     1 valid identities found'\n"
            )
            (bin_dir / "security").chmod(0o755)
            wrong_cert = subprocess.run(
                ["bash", script],
                capture_output=True, text=True,
                env={
                    **base_env,
                    "PATH": f"{bin_dir}:{base_env['PATH']}",
                    "RIARC_SIGN_MODE": "release",
                    "RIARC_CODESIGN_IDENTITY": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
                },
            )
            self.assertEqual(wrong_cert.returncode, 2)
            self.assertIn("Developer ID Application", wrong_cert.stderr)

        missing_keychain = subprocess.run(
            ["bash", script, "--keychain", "/nonexistent/riarc.keychain-db"],
            capture_output=True, text=True,
            env={**base_env, "RIARC_SIGN_MODE": "dev"},
        )
        self.assertEqual(missing_keychain.returncode, 2)
        self.assertIn("keychain not found", missing_keychain.stderr.lower())

    def test_entitlements_use_only_valid_hardened_runtime_keys(self):
        import plistlib

        app_plist = plistlib.loads((REPO / "config/entitlements/app.plist").read_bytes())
        valid_app_keys = {
            "com.apple.security.device.audio-input",
            "com.apple.security.device.camera",
            "com.apple.security.personal-information.location",
        }
        self.assertEqual(set(app_plist.keys()), valid_app_keys)
        self.assertTrue(all(v is True for v in app_plist.values()))

        helper_jit_plist = plistlib.loads((REPO / "config/entitlements/helper-jit.plist").read_bytes())
        self.assertEqual(helper_jit_plist, {"com.apple.security.cs.allow-jit": True})

    def test_package_app_rebrands_signs_inside_out_and_preserves_output_on_failure(self):
        import os
        import plistlib

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            # Compile a tiny real Mach-O executable and dylib so codesign can sign and verify deeply.
            src_c = root / "stub.c"
            src_c.write_text("int main(void) { return 0; }\n")
            dylib_c = root / "libstub.c"
            dylib_c.write_text("int riarc_stub(void) { return 1; }\n")
            stub_exe = root / "stub_exe"
            stub_dylib = root / "libstub.dylib"
            subprocess.run(["xcrun", "clang", "-o", str(stub_exe), str(src_c)], check=True)
            subprocess.run(["xcrun", "clang", "-dynamiclib", "-o", str(stub_dylib), str(dylib_c)], check=True)

            engine_app = root / "Chromium.app"
            (engine_app / "Contents/MacOS").mkdir(parents=True)
            (engine_app / "Contents/Resources/en.lproj").mkdir(parents=True)
            (engine_app / "Contents/PkgInfo").write_bytes(b"APPLCr24")
            (engine_app / "Contents/Resources/Assets.car").write_bytes(b"upstream-assets")
            shutil.copy2(stub_exe, engine_app / "Contents/MacOS/Chromium")
            with (engine_app / "Contents/Info.plist").open("wb") as handle:
                plistlib.dump({
                    "CFBundleExecutable": "Chromium",
                    "CFBundleIconName": "AppIcon",
                    "CFBundleIdentifier": "org.chromium.Chromium",
                    "CFBundleName": "Chromium",
                    "CFBundleDisplayName": "Chromium",
                    "CFBundleShortVersionString": "155.0.8059.84",
                    "CFBundleSignature": "Cr24",
                    "KSProductID": "org.chromium.Chromium",
                    "KSChannelID": "stable",
                    "CFBundleURLTypes": [
                        {"CFBundleURLName": "Web", "CFBundleURLSchemes": ["http", "https"]},
                        {"CFBundleURLName": "Direct", "CFBundleURLSchemes": ["chromium"]},
                    ],
                    "CFBundleDocumentTypes": [
                        {"CFBundleTypeRole": "Viewer", "LSItemContentTypes": ["public.html"]},
                        {"CFBundleTypeRole": "Viewer", "LSItemContentTypes": ["org.chromium.extension"]},
                        {"CFBundleTypeRole": "Viewer", "LSItemContentTypes": ["org.chromium.shortcut"]},
                    ],
                    "UTExportedTypeDeclarations": [
                        {"UTTypeIdentifier": "org.chromium.extension", "UTTypeDescription": "Chromium Extension"},
                        {"UTTypeIdentifier": "org.chromium.shortcut", "UTTypeDescription": "Chromium Shortcut"},
                    ],
                }, handle)
            (engine_app / "Contents/Resources/en.lproj/InfoPlist.strings").write_text(
                '"CFBundleGetInfoString" = "Chromium 155.0.8059.84, Copyright 2026 The Chromium Authors.";\n'
                '"Chromium Shortcut" = "Chromium Shortcut";\n'
                '"NSCameraUsageDescription" = "Once Chromium has access, websites will be able to ask you for access.";\n'
                '"NSHumanReadableCopyright" = "Copyright 2026 The Chromium Authors.";\n'
            )

            fw_ver = engine_app / "Contents/Frameworks/Chromium Framework.framework/Versions/155.0.8059.84"
            (fw_ver / "Resources").mkdir(parents=True)
            (fw_ver / "Libraries").mkdir(parents=True)
            (fw_ver / "Helpers").mkdir(parents=True)
            shutil.copy2(stub_dylib, fw_ver / "Chromium Framework")
            shutil.copy2(stub_dylib, fw_ver / "Libraries/libstub.dylib")
            shutil.copy2(stub_exe, fw_ver / "Helpers/web_app_shortcut_copier")
            # Ensure owner-only executable mode (0700) is still discovered and signed.
            (fw_ver / "Helpers/web_app_shortcut_copier").chmod(0o700)
            with (fw_ver / "Resources/Info.plist").open("wb") as handle:
                plistlib.dump({
                    "CFBundleExecutable": "Chromium Framework",
                    "CFBundleIdentifier": "org.chromium.Chromium.framework",
                    "CFBundleShortVersionString": "155.0.8059.84",
                }, handle)
            with (fw_ver / "Resources/app_mode-Info.plist").open("wb") as handle:
                plistlib.dump({
                    "CFBundleIdentifier": "org.chromium.Chromium.app.@APP_MODE_SHORTCUT_ID@",
                }, handle)

            for helper_name, helper_id in (
                ("Chromium Helper (Renderer).app", "org.chromium.Chromium.helper.renderer"),
                ("Chromium Helper (Alerts).app", "org.chromium.Chromium.framework.AlertNotificationService"),
            ):
                exe_name = helper_name[:-4]
                helper_dir = fw_ver / "Helpers" / helper_name
                (helper_dir / "Contents/MacOS").mkdir(parents=True)
                shutil.copy2(stub_exe, helper_dir / "Contents/MacOS" / exe_name)
                with (helper_dir / "Contents/Info.plist").open("wb") as handle:
                    plistlib.dump({
                        "CFBundleExecutable": exe_name,
                        "CFBundleIdentifier": helper_id,
                        "CFBundleName": exe_name,
                        "CFBundleDisplayName": exe_name,
                    }, handle)
                if "Alerts" in helper_name:
                    with (helper_dir / "Contents/Info.plist").open("wb") as handle:
                        plistlib.dump({
                            "CFBundleExecutable": exe_name,
                            "CFBundleIconName": "AppIcon",
                            "CFBundleIdentifier": helper_id,
                            "CFBundleName": exe_name,
                            "CFBundleDisplayName": exe_name,
                        }, handle)
                    (helper_dir / "Contents/Resources/base.lproj").mkdir(parents=True)
                    (helper_dir / "Contents/Resources/Assets.car").write_bytes(b"alert-assets")
                    with (helper_dir / "Contents/Resources/base.lproj/InfoPlist.strings").open("wb") as handle:
                        plistlib.dump({"CFBundleDisplayName": "Chromium"}, handle, fmt=plistlib.FMT_BINARY)

            fw_root = engine_app / "Contents/Frameworks/Chromium Framework.framework"
            (fw_root / "Versions/Current").symlink_to("155.0.8059.84")
            (fw_root / "Chromium Framework").symlink_to("Versions/Current/Chromium Framework")
            (fw_root / "Resources").symlink_to("Versions/Current/Resources")
            (fw_root / "Helpers").symlink_to("Versions/Current/Helpers")
            (fw_root / "Libraries").symlink_to("Versions/Current/Libraries")

            custom_icon = root / "custom.icns"
            custom_icon.write_bytes(b"icns-custom-bytes")
            output_app = root / "out/Riarc.app"
            env = {
                **os.environ,
                "RIARC_CLIENT_EXECUTABLE": str(stub_exe),
                "RIARC_SIGN_MODE": "dev",
                "RIARC_LOCAL_CONFIG": "",
            }
            env.pop("RIARC_CODESIGN_IDENTITY", None)
            env.pop("RIARC_RELEASE", None)
            env.pop("RIARC_CODESIGN_KEYCHAIN", None)

            proc = subprocess.run(
                [
                    "bash", str(REPO / "scripts/package-app.sh"),
                    "--engine", str(engine_app),
                    "--output", f"{output_app}/",
                    "--icon", str(custom_icon),
                ],
                capture_output=True, text=True, env=env,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)

            outer_plist = plistlib.loads((output_app / "Contents/Info.plist").read_bytes())
            self.assertEqual(outer_plist["CFBundleIdentifier"], "com.riarc.browser")
            self.assertEqual(outer_plist["CFBundleExecutable"], "RiArc")
            self.assertEqual(outer_plist["CFBundleName"], "RiArc")
            self.assertEqual(outer_plist["CFBundleDisplayName"], "RiArc")
            self.assertEqual(outer_plist["CrProductDirName"], "RiArc")
            self.assertTrue((output_app / "Contents/MacOS/RiArc").is_file())
            self.assertEqual(outer_plist["CFBundleSignature"], "????")
            self.assertNotIn("RiarcReleaseBuild", outer_plist)
            self.assertNotIn("CFBundleIconName", outer_plist)
            self.assertEqual((output_app / "Contents/PkgInfo").read_bytes(), b"APPL????")
            self.assertEqual((output_app / "Contents/Resources/app.icns").read_bytes(), b"icns-custom-bytes")
            self.assertFalse((output_app / "Contents/Resources/Assets.car").exists())
            self.assertNotIn("KSProductID", outer_plist)
            self.assertNotIn("KSChannelID", outer_plist)
            self.assertNotIn("UTExportedTypeDeclarations", outer_plist)
            schemes = [s for entry in outer_plist["CFBundleURLTypes"] for s in entry["CFBundleURLSchemes"]]
            self.assertIn("riarc", schemes)
            self.assertNotIn("chromium", schemes)
            doc_utis = [u for entry in outer_plist["CFBundleDocumentTypes"] for u in entry["LSItemContentTypes"]]
            self.assertEqual(doc_utis, ["public.html"])

            en_strings = plistlib.loads((output_app / "Contents/Resources/en.lproj/InfoPlist.strings").read_bytes())
            self.assertNotIn("Chromium Shortcut", en_strings)
            self.assertEqual(en_strings["CFBundleDisplayName"], "RiArc")
            self.assertEqual(en_strings["CFBundleName"], "RiArc")
            self.assertIn("Once RiArc has access", en_strings["NSCameraUsageDescription"])
            self.assertIn("The Chromium Authors", en_strings["NSHumanReadableCopyright"])
            self.assertTrue(en_strings["CFBundleGetInfoString"].startswith("RiArc 155.0.8059.84"))

            out_fw = output_app / "Contents/Frameworks/Chromium Framework.framework/Versions/Current"
            self.assertEqual(
                plistlib.loads((out_fw / "Resources/Info.plist").read_bytes())["CFBundleIdentifier"],
                "com.riarc.browser.framework",
            )
            self.assertEqual(
                plistlib.loads((out_fw / "Resources/app_mode-Info.plist").read_bytes())["CFBundleIdentifier"],
                "com.riarc.browser.app.@APP_MODE_SHORTCUT_ID@",
            )
            renderer_plist = plistlib.loads((out_fw / "Helpers/Chromium Helper (Renderer).app/Contents/Info.plist").read_bytes())
            self.assertEqual(renderer_plist["CFBundleIdentifier"], "com.riarc.browser.helper.renderer")
            self.assertEqual(renderer_plist["CFBundleDisplayName"], "RiArc Helper (Renderer)")
            alerts_plist = plistlib.loads((out_fw / "Helpers/Chromium Helper (Alerts).app/Contents/Info.plist").read_bytes())
            self.assertEqual(alerts_plist["CFBundleIdentifier"], "com.riarc.browser.framework.AlertNotificationService")
            self.assertNotIn("CFBundleIconName", alerts_plist)
            self.assertEqual(
                (out_fw / "Helpers/Chromium Helper (Alerts).app/Contents/Resources/app.icns").read_bytes(),
                b"icns-custom-bytes",
            )
            self.assertFalse(
                (out_fw / "Helpers/Chromium Helper (Alerts).app/Contents/Resources/Assets.car").exists()
            )
            alerts_strings = plistlib.loads(
                (out_fw / "Helpers/Chromium Helper (Alerts).app/Contents/Resources/base.lproj/InfoPlist.strings").read_bytes()
            )
            self.assertEqual(alerts_strings["CFBundleDisplayName"], "RiArc")

            verify = subprocess.run(
                ["codesign", "--verify", "--deep", "--strict", str(output_app)],
                capture_output=True, text=True,
            )
            self.assertEqual(verify.returncode, 0, verify.stderr)

            # Atomic output preservation: a failure during signing (after staging and rebranding)
            # must leave the existing output bundle untouched and clean up the staging directory.
            marker = output_app / "Contents/Resources/existing-marker.txt"
            marker.write_text("preserved")
            fake_bin = root / "fake-bin"
            fake_bin.mkdir()
            (fake_bin / "codesign").write_text("#!/usr/bin/env bash\necho 'simulated codesign failure' >&2\nexit 1\n")
            (fake_bin / "codesign").chmod(0o755)
            failed = subprocess.run(
                ["bash", str(REPO / "scripts/package-app.sh"), "--engine", str(engine_app), "--output", str(output_app)],
                capture_output=True, text=True,
                env={**env, "PATH": f"{fake_bin}:{env['PATH']}"},
            )
            self.assertNotEqual(failed.returncode, 0)
            self.assertIn("simulated codesign failure", failed.stderr)
            self.assertEqual(marker.read_text(), "preserved")
            self.assertEqual(list((root / "out").glob(".riarc-package.*")), [])

    def test_local_dev_signing_config_applies_only_in_dev_mode(self):
        import os
        import plistlib

        script = str(REPO / "scripts/package-app.sh")
        dev_sha1 = "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB"
        rel_sha1 = "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC"

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            fake_keychain = root / "dev.keychain-db"
            fake_keychain.write_text("stub-keychain")
            local_env = root / "local.env"
            local_env.write_text(
                f'RIARC_CODESIGN_IDENTITY="{dev_sha1}"\n'
                f'RIARC_CODESIGN_KEYCHAIN="{fake_keychain}"\n'
            )
            release_local_env = root / "release-local.env"
            release_local_env.write_text(
                f'RIARC_CODESIGN_IDENTITY="{rel_sha1}"\n'
                f'RIARC_CODESIGN_KEYCHAIN="{fake_keychain}"\n'
            )

            bin_dir = root / "bin"
            bin_dir.mkdir()
            codesign_log = root / "codesign.log"
            (bin_dir / "security").write_text(
                "#!/usr/bin/env bash\n"
                f"echo '  1) {dev_sha1} \"Apple Development: dev@example.com (TEAM123456)\"'\n"
                f"echo '  2) {rel_sha1} \"Developer ID Application: Example Corp (TEAM123456)\"'\n"
                "echo '     2 valid identities found'\n"
            )
            (bin_dir / "security").chmod(0o755)
            (bin_dir / "codesign").write_text(
                f"#!/usr/bin/env bash\n"
                f"printf '%s\\n' \"$*\" >> \"{codesign_log}\"\n"
                "exit 0\n"
            )
            (bin_dir / "codesign").chmod(0o755)

            stub_exe = root / "stub_exe"
            stub_exe.write_text("#!/bin/sh\nexit 0\n")
            stub_exe.chmod(0o755)
            engine_app = root / "Chromium.app"
            (engine_app / "Contents/MacOS").mkdir(parents=True)
            shutil.copy2(stub_exe, engine_app / "Contents/MacOS/Chromium")
            with (engine_app / "Contents/Info.plist").open("wb") as handle:
                plistlib.dump({
                    "CFBundleExecutable": "Chromium",
                    "CFBundleIdentifier": "org.chromium.Chromium",
                    "CFBundleName": "Chromium",
                    "CFBundleDisplayName": "Chromium",
                    "CFBundleShortVersionString": "155.0.8059.84",
                }, handle)
            fw_ver = engine_app / "Contents/Frameworks/Chromium Framework.framework/Versions/155.0.8059.84"
            (fw_ver / "Resources").mkdir(parents=True)
            with (fw_ver / "Resources/Info.plist").open("wb") as handle:
                plistlib.dump({
                    "CFBundleExecutable": "Chromium Framework",
                    "CFBundleIdentifier": "org.chromium.Chromium.framework",
                    "CFBundleShortVersionString": "155.0.8059.84",
                }, handle)
            fw_root = engine_app / "Contents/Frameworks/Chromium Framework.framework"
            (fw_root / "Versions/Current").symlink_to("155.0.8059.84")

            base_env = dict(os.environ)
            base_env.pop("RIARC_CODESIGN_IDENTITY", None)
            base_env.pop("RIARC_CODESIGN_KEYCHAIN", None)
            base_env.pop("RIARC_SIGN_MODE", None)
            base_env.pop("RIARC_RELEASE", None)
            base_env["PATH"] = f"{bin_dir}:{base_env['PATH']}"
            base_env["RIARC_CLIENT_EXECUTABLE"] = str(stub_exe)

            # 1. Dev mode loads RIARC_CODESIGN_IDENTITY and RIARC_CODESIGN_KEYCHAIN from local.env.
            dev_out = root / "out/DevSigned.app"
            dev_proc = subprocess.run(
                ["bash", script, "--engine", str(engine_app), "--output", str(dev_out)],
                capture_output=True, text=True,
                env={**base_env, "RIARC_SIGN_MODE": "dev", "RIARC_LOCAL_CONFIG": str(local_env)},
            )
            self.assertEqual(dev_proc.returncode, 0, dev_proc.stderr)
            self.assertIn(dev_sha1, dev_proc.stdout)
            log_text = codesign_log.read_text()
            self.assertIn(f"--sign {dev_sha1} --keychain {fake_keychain}", log_text)

            # 2. Explicit RIARC_CODESIGN_IDENTITY="-" overrides local.env in dev mode.
            codesign_log.unlink()
            adhoc_out = root / "out/AdhocOverride.app"
            adhoc_proc = subprocess.run(
                ["bash", script, "--engine", str(engine_app), "--output", str(adhoc_out)],
                capture_output=True, text=True,
                env={
                    **base_env,
                    "RIARC_SIGN_MODE": "dev",
                    "RIARC_LOCAL_CONFIG": str(local_env),
                    "RIARC_CODESIGN_IDENTITY": "-",
                },
            )
            self.assertEqual(adhoc_proc.returncode, 0, adhoc_proc.stderr)
            self.assertIn("ad-hoc (-)", adhoc_proc.stdout)
            self.assertIn("--sign -", codesign_log.read_text())

            # 3. Release mode must ignore local.env even when it contains a Developer ID identity.
            release_proc = subprocess.run(
                ["bash", script, "--engine", str(engine_app), "--output", str(root / "out/Release.app")],
                capture_output=True, text=True,
                env={**base_env, "RIARC_SIGN_MODE": "release", "RIARC_LOCAL_CONFIG": str(release_local_env)},
            )
            self.assertEqual(release_proc.returncode, 2)
            self.assertIn("RIARC_CODESIGN_IDENTITY", release_proc.stderr)

            # 4. Explicit nonexistent RIARC_LOCAL_CONFIG fails closed in dev mode.
            missing_cfg = subprocess.run(
                ["bash", script, "--engine", str(engine_app), "--output", str(root / "out/Missing.app")],
                capture_output=True, text=True,
                env={**base_env, "RIARC_SIGN_MODE": "dev", "RIARC_LOCAL_CONFIG": str(root / "nope.env")},
            )
            self.assertEqual(missing_cfg.returncode, 2)
            self.assertIn("Local signing config not found", missing_cfg.stderr)

    @staticmethod
    def copy_pipeline(repo):
        shutil.copytree(REPO / "scripts", repo / "scripts",
                        ignore=shutil.ignore_patterns("__pycache__"))
        shutil.copytree(REPO / "sdk", repo / "sdk")
        (repo / "patches/chromium").mkdir(parents=True)
        shutil.copytree(REPO / "config", repo / "config")
        (repo / "engine").mkdir()
