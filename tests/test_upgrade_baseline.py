"""Validator tests only; these do not count as real Chromium runtime evidence."""

import copy
from pathlib import Path
import tempfile
import unittest

from run_sdk_contract import ContractFailure, verify_baseline
from source_boundary import source_digest


class UpgradeBaselineTests(unittest.TestCase):
    def setUp(self):
        self.sources = {"/sdk/include": "public", "/tests": "tests"}
        self.baseline = {
            "contract": "riarc.chromium-sdk.v2", "mode": "smoke",
            "status": "smoke-pass", "upper_source_sha256": self.sources,
            "client_dylib_sha256": "frozen-client",
            "builds": [{"api_version": "2", "engine_version": "155.0.8059.79",
                        "chromium_revision": "original-revision"}],
        }

    def test_accepts_original_frozen_client_and_sources(self):
        self.assertEqual(verify_baseline(self.baseline, self.sources, "frozen-client"),
                         self.baseline["builds"][0])

    def test_rejects_rebuilt_client_or_changed_tests(self):
        with self.assertRaises(ContractFailure):
            verify_baseline(self.baseline, self.sources, "rebuilt-client")
        with self.assertRaises(ContractFailure):
            verify_baseline(self.baseline, {**self.sources, "/tests": "changed"},
                            "frozen-client")

    def test_rejects_replacing_the_frozen_source_set(self):
        with self.assertRaises(ContractFailure):
            verify_baseline(self.baseline, {"/sdk/include": "public"}, "frozen-client")

    def test_rejects_non_smoke_or_incompatible_baseline(self):
        for field, value in (("status", "pass"), ("builds", [])):
            baseline = copy.deepcopy(self.baseline)
            baseline[field] = value
            with self.assertRaises(ContractFailure):
                verify_baseline(baseline, self.sources, "frozen-client")
        baseline = copy.deepcopy(self.baseline)
        baseline["builds"][0]["api_version"] = "1"
        with self.assertRaises(ContractFailure):
            verify_baseline(baseline, self.sources, "frozen-client")

    def test_python_scenario_changes_affect_source_fingerprint(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            scenario = root / "scenario.py"
            scenario.write_text("expected = 'original'\n")
            before = source_digest(root)
            scenario.write_text("expected = 'weakened'\n")
            self.assertNotEqual(before, source_digest(root))


if __name__ == "__main__":
    unittest.main()
