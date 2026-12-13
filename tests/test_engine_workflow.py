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

    @staticmethod
    def copy_pipeline(repo):
        shutil.copytree(REPO / "scripts", repo / "scripts",
                        ignore=shutil.ignore_patterns("__pycache__"))
        shutil.copytree(REPO / "sdk", repo / "sdk")
        (repo / "patches/chromium").mkdir(parents=True)
        shutil.copytree(REPO / "config", repo / "config")
        (repo / "engine").mkdir()
