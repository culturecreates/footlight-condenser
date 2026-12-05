"""Fail-closed checks for zero-test runtime discovery, including Minitest exit 1."""
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / "script/ci/verify_zero_test_inventory.py"
spec = importlib.util.spec_from_file_location("verify_zero_test_inventory", SCRIPT)
v = importlib.util.module_from_spec(spec)
spec.loader.exec_module(v)

class DiscoveryReceiptTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)
        self.root = self.work / "repo"
        test = self.root / "test/services/sample_test.rb"
        test.parent.mkdir(parents=True)
        test.write_text('test "sample" do\n  assert true\nend\n')
        self.data = {
            "schema_version": 1, "collection": "runtime_discovery_without_execution",
            "tests": [{"id": "SampleTest#test_sample", "file": "test/services/sample_test.rb",
                       "source_sha256": hashlib.sha256(test.read_bytes()).hexdigest()}],
        }
        self.inventory = self.work / "inventory.json"
        self.log = self.work / "run.log"
        self.inventory.write_text(json.dumps(self.data))
        self.log.write_text("# Running:\n\nFinished in 0.024s, 0.0 runs/s.\n"
                            "0 runs, 0 assertions, 0 failures, 0 errors, 0 skips\n")

    def check(self, code=1):
        return v.verify(self.root, self.inventory, self.log, code)

    def test_expected_minitest_exit_one_is_accepted_with_valid_receipts(self):
        self.assertEqual(1, self.check()["runner_exit_code"])

    def test_zero_exit_is_also_accepted_if_clean(self):
        self.assertEqual(0, self.check(0)["runner_exit_code"])

    def test_other_nonzero_is_never_accepted(self):
        with self.assertRaisesRegex(ValueError, "exit code"):
            self.check(2)

    def test_genuine_test_failure_is_never_masked(self):
        self.log.write_text("# Running:\nFinished in 0.1s\n1 runs, 1 assertions, 1 failures, 0 errors, 0 skips\n")
        with self.assertRaisesRegex(ValueError, "zero-test"):
            self.check()

    def test_missing_summary_is_not_a_success(self):
        self.log.write_text("bundler aborted\n")
        with self.assertRaisesRegex(ValueError, "zero-test"):
            self.check()

    def test_missing_inventory_is_not_a_success(self):
        self.inventory.unlink()
        with self.assertRaisesRegex(ValueError, "Missing inventory"):
            self.check()

    def test_corrupt_inventory_is_not_a_success(self):
        self.data["tests"] = []
        self.inventory.write_text(json.dumps(self.data))
        with self.assertRaisesRegex(ValueError, "Empty"):
            self.check()

    def test_duplicate_runtime_ids_are_rejected(self):
        self.data["tests"].append(dict(self.data["tests"][0]))
        self.inventory.write_text(json.dumps(self.data))
        with self.assertRaisesRegex(ValueError, "duplicate"):
            self.check()

    def test_changed_test_source_hash_is_rejected(self):
        (self.root / "test/services/sample_test.rb").write_text("changed")
        with self.assertRaisesRegex(ValueError, "source hash"):
            self.check()

    def test_invalid_inventory_schema_is_rejected(self):
        self.data["collection"] = "made_up"
        self.inventory.write_text(json.dumps(self.data))
        with self.assertRaisesRegex(ValueError, "schema"):
            self.check()

if __name__ == "__main__":
    unittest.main()
