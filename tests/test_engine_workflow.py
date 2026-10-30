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

    @staticmethod
    def copy_pipeline(repo):
        shutil.copytree(REPO / "scripts", repo / "scripts",
                        ignore=shutil.ignore_patterns("__pycache__"))
        shutil.copytree(REPO / "sdk", repo / "sdk")
        (repo / "patches/chromium").mkdir(parents=True)
        shutil.copytree(REPO / "config", repo / "config")
        (repo / "engine").mkdir()
