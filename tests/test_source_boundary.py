"""Unit tests for the source boundary checker CLI and ratchet rules."""

from __future__ import annotations

from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


REPO_ROOT = Path(__file__).resolve().parents[1]
SCRIPT_PATH = REPO_ROOT / "tests/source_boundary.py"


class SourceBoundaryCLITests(unittest.TestCase):
    def _run_cli(self, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(SCRIPT_PATH), *args],
            cwd=str(REPO_ROOT),
            capture_output=True,
            text=True,
        )

    def test_repository_client_and_samples_pass(self):
        for scan_dir in ("samples", "client"):
            proc = self._run_cli("--scan-dir", scan_dir)
            self.assertEqual(proc.returncode, 0, msg=f"{scan_dir} failed:\n{proc.stderr}")
            self.assertEqual(proc.stderr, "")

    def test_rejects_chromium_include_and_backend_symbols(self):
        with tempfile.TemporaryDirectory(prefix="riarc-boundary-") as temp_dir:
            root = Path(temp_dir)
            bad_mm = root / "samples/macos/bad.mm"
            bad_mm.parent.mkdir(parents=True)
            bad_mm.write_text('#include "content/public/browser/web_contents.h"\n', encoding="utf-8")

            proc = self._run_cli("--repo-root", str(root), "--scan-dir", str(root / "samples"))
            self.assertEqual(proc.returncode, 1)
            self.assertIn("bad.mm:1:", proc.stderr)
            self.assertIn('#include "content/', proc.stderr)

            bad_mm.write_text("import WebKit\nlet view = WKWebView()\n", encoding="utf-8")
            proc = self._run_cli("--repo-root", str(root), "--scan-dir", str(root / "samples"))
            self.assertEqual(proc.returncode, 1)
            self.assertIn("import WebKit", proc.stderr)
            self.assertIn("WKWebView", proc.stderr)

    def test_engine_entrypoints_allowed_only_under_client_macos_app(self):
        with tempfile.TemporaryDirectory(prefix="riarc-entrypoint-") as temp_dir:
            root = Path(temp_dir)
            app_main = root / "client/macos/App/RiArcMain.swift"
            app_main.parent.mkdir(parents=True)
            app_main.write_text("func start() { _ = ri_engine_run(nil) }\n", encoding="utf-8")

            ok = self._run_cli("--repo-root", str(root), "--scan-dir", str(root / "client"))
            self.assertEqual(ok.returncode, 0, msg=ok.stderr)

            leaked_ui = root / "client/macos/UI/Leaked.swift"
            leaked_ui.parent.mkdir(parents=True)
            leaked_ui.write_text("func bad() { _ = ri_engine_run(nil) }\n", encoding="utf-8")

            fail_run = self._run_cli("--repo-root", str(root), "--scan-dir", str(root / "client"))
            self.assertEqual(fail_run.returncode, 1)
            self.assertIn("ri_engine_run", fail_run.stderr)
            self.assertIn("Leaked.swift", fail_run.stderr)

            leaked_ui.write_text("func bad() { _ = ri_get_api_versioned(2) }\n", encoding="utf-8")
            fail_api = self._run_cli("--repo-root", str(root), "--scan-dir", str(root / "client"))
            self.assertEqual(fail_api.returncode, 1)
            self.assertIn("ri_get_api_versioned", fail_api.stderr)

            sample_leak = root / "samples/macos/sample.mm"
            sample_leak.parent.mkdir(parents=True)
            sample_leak.write_text("void f() { ri_get_api_versioned(2); }\n", encoding="utf-8")
            fail_sample = self._run_cli("--repo-root", str(root), "--scan-dir", str(root / "samples"))
            self.assertEqual(fail_sample.returncode, 1)
            self.assertIn("ri_get_api_versioned", fail_sample.stderr)

    def test_missing_scan_dir_exits_nonzero(self):
        with tempfile.TemporaryDirectory(prefix="riarc-missing-") as temp_dir:
            missing = Path(temp_dir) / "does-not-exist"
            proc = self._run_cli("--scan-dir", str(missing))
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("does not exist", proc.stderr)


if __name__ == "__main__":
    unittest.main()
