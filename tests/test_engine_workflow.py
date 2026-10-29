"""Regression checks for canonical engine validation and idempotent SDK hooks."""

from contextlib import redirect_stdout
import importlib.util
import io
import json
from pathlib import Path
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

    def test_hooks_correct_gfx_dependency_and_preserve_unchanged_files(self):
        module = load_script("apply-chromium-hooks")
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory)
            browser = source / "chrome/browser"
            browser.mkdir(parents=True)
            sdk = source / "riarc/sdk/chromium"
            sdk.mkdir(parents=True)
            for name in ("ri_sdk.mm", "ri_chrome_main_extra_parts.h", "ri_chrome_main_extra_parts.mm",
                         "ri_application_events.h", "ri_application_events.mm"):
                (sdk / name).touch()
            (browser / "chrome_browser_main.cc").write_text(
                '#include "build/build_config.h"\n'
                '  main_parts->AddParts(std::make_unique<ChromeBrowserMainExtraPartsMac>());\n'
                '  StartupProfilePathInfo startup_profile_path_info =\n'
                '      GetStartupProfilePath(current_directory, command_line,\n')
            (browser / "app_controller_mac.mm").write_text(
                '#import "chrome/browser/app_controller_mac.h"\n'
                '- (void)openStartupTabsReplacingNTP:(StartupTabs)tabs {\n'
                '  // Handle the case where we\'re dispatching a command from a sender that\'s in a\n'
                '  // Bring all browser windows to the front. Specifically, this brings them in\n')
            (browser / "BUILD.gn").write_text(
                'source_set("core") {\n  deps = [\n    "//ui/gfx/image",\n  ]\n}\n')
            with patch("sys.argv", ["apply-chromium-hooks", str(source)]), redirect_stdout(io.StringIO()):
                module.main()
                tracked = [browser / "BUILD.gn", browser / "chrome_browser_main.cc",
                           browser / "app_controller_mac.mm", sdk / "BUILD.gn"]
                before = [(path.read_bytes(), path.stat().st_mtime_ns) for path in tracked]
                module.main()
                after = [(path.read_bytes(), path.stat().st_mtime_ns) for path in tracked]
            self.assertEqual(before, after)
            deps = (browser / "BUILD.gn").read_text()
            self.assertIn('"//ui/gfx"', deps)
            self.assertNotIn('"//ui/gfx/image"', deps)
