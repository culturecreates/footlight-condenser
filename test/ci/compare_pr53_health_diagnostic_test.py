"""Unit checks for isolated base/head Health diagnostic classification."""
import importlib.util
from pathlib import Path
import json
import tempfile
import unittest

PATH = Path(__file__).resolve().parents[2] / "script/ci/compare_pr53_health_diagnostic.py"
spec = importlib.util.spec_from_file_location("compare_pr53_health_diagnostic", PATH)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


class HealthDiagnosticCompareTest(unittest.TestCase):
    def setUp(self):
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        self.root = Path(td.name)
        self.path = self.root / "results.json"
        self.exit = self.root / "exit.txt"

    def observed(self, outcome):
        self.path.write_text(json.dumps({"tests": [{
            "id": mod.EXPECTED, "outcome": outcome, "assertions": 3, "failure_classes": []
        }]}))
        self.exit.write_text("0" if outcome in ("pass", "skip") else "1")
        return mod.observe(self.path, self.exit)

    def test_focused_pass_on_both_does_not_claim_full_pass(self):
        result = mod.compare(self.observed("pass"), self.observed("pass"))
        self.assertEqual("FOCUSED_TEST_PASSES_BOTH_ORDER_OR_INTERACTION_NOT_EXCLUDED", result["conclusion"])
        self.assertEqual("DIAGNOSTIC_ONLY", result["status"])

    def test_focused_failure_on_both_is_not_claimed_as_new_regression(self):
        result = mod.compare(self.observed("failure"), self.observed("failure"))
        self.assertEqual("FOCUSED_FAILURE_PRESENT_ON_BOTH_BASE_AND_HEAD", result["conclusion"])

    def test_candidate_only_failure_is_classified(self):
        result = mod.compare(self.observed("pass"), self.observed("failure"))
        self.assertEqual("FOCUSED_FAILURE_CANDIDATE_ONLY", result["conclusion"])

    def test_baseline_only_failure_is_classified(self):
        result = mod.compare(self.observed("failure"), self.observed("pass"))
        self.assertEqual("FOCUSED_FAILURE_BASELINE_ONLY", result["conclusion"])

    def test_skips_are_inconclusive(self):
        result = mod.compare(self.observed("skip"), self.observed("pass"))
        self.assertEqual("FOCUSED_COMPARISON_INCONCLUSIVE", result["conclusion"])

    def test_missing_report_rejected(self):
        with self.assertRaises(OSError):
            mod.observe(self.path, self.exit)

    def test_wrong_test_rejected(self):
        self.observed("pass")
        self.path.write_text(json.dumps({"tests": [{"id": "AnotherTest#test_not_our_target", "outcome": "pass"}]}))
        with self.assertRaisesRegex(ValueError, "Expected exactly"):
            mod.observe(self.path, self.exit)

    def test_report_exit_inconsistency_rejected(self):
        self.observed("failure")
        self.exit.write_text("0")
        with self.assertRaisesRegex(ValueError, "disagree"):
            mod.observe(self.path, self.exit)


if __name__ == "__main__":
    unittest.main()
