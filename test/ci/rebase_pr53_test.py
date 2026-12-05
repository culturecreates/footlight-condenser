"""Offline checks for the PR53 rebase planner and its independent verifier."""
import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / "script/ci"))
import rebase_pr53 as planner
import verify_rebase_pr53 as oracle


class RebaseProofTest(unittest.TestCase):
    def setUp(self):
        self.core = {f"ExampleTest#test_core_{i}" for i in range(621)}
        self.base = {"ExampleTest#test_core_0": {"id": "ExampleTest#test_core_0", "file": "test/models/example_test.rb"},
                     "ChangedTest#test_existing": {"id": "ChangedTest#test_existing", "file": "test/services/changed_test.rb"}}
        self.head = {**self.base,
                     "ChangedTest#test_new": {"id": "ChangedTest#test_new", "file": "test/services/changed_test.rb"}}
        self.changed = {"test/services/changed_test.rb"}
        self.model = {"node_test_ids": {"S29": sorted(self.core), "S28": [], "S23": []},
                      "observed_file_tests": {"app/services/distillator/cache_index_query.rb": []},
                      "inventory_ids": sorted(self.core),
                      "file_test_ids": {}}

    def result_rows(self, ids):
        return {i: {"id": i, "assertions": 2, "outcome": "pass"} for i in ids}

    def test_rebase_adds_test_method_in_existing_modified_file(self):
        plan = planner.construct(self.core, self.base, self.head, self.changed)
        self.assertIn("ChangedTest#test_new", plan["test_ids"])
        self.assertIn("ChangedTest#test_existing", plan["test_ids"])
        self.assertIn("ChangedTest#test_new", plan["new_runtime_ids"])

    def test_rebase_drops_missing_reference_but_reports_it(self):
        plan = planner.construct(self.core, self.base, self.head, self.changed)
        self.assertEqual(620, len(plan["missing_reference_ids"]))
        self.assertEqual(3, plan["selected_count"])

    def test_nonexistent_new_test_does_not_get_invented(self):
        plan = planner.construct(self.core, self.base, self.base, set())
        self.assertEqual([], plan["new_runtime_ids"])
        self.assertEqual(["ExampleTest#test_core_0"], plan["test_ids"])

    def test_new_test_outside_modified_file_is_still_added(self):
        head = {**self.head, "ElsewhereTest#test_brand_new":
                {"id": "ElsewhereTest#test_brand_new", "file": "test/jobs/elsewhere_test.rb"}}
        plan = planner.construct(self.core, self.base, head, self.changed)
        self.assertIn("ElsewhereTest#test_brand_new", plan["test_ids"])

    def test_independent_verifier_catches_missing_added_test(self):
        plan = planner.construct(self.core, self.base, self.head, self.changed)
        planned = {**plan, "test_ids": [x for x in plan["test_ids"] if not x.endswith("#test_new")]}
        selected = self.result_rows(planned["test_ids"])
        full = self.result_rows(self.head)
        checked = oracle.validate(planned, self.model, self.base, self.head, self.changed, selected, full, 0, 0)
        self.assertEqual("FAIL_REBASE_PROOF", checked["status"])
        self.assertIn("Rebased test selection differs from independent union", checked["problems"])

    def test_independent_verifier_catches_missing_full_failure(self):
        plan = planner.construct(self.core, self.base, self.head, self.changed)
        selected = self.result_rows(plan["test_ids"])
        full = self.result_rows(self.head)
        full["ChangedTest#test_new"]["outcome"] = "failure"
        checked = oracle.validate(plan, self.model, self.base, self.head, self.changed, selected, full, 0, 1)
        self.assertEqual("FAIL_REBASE_PROOF", checked["status"])
        self.assertTrue(any("Different outcomes" in problem for problem in checked["problems"]))

    def test_independent_verifier_accepts_exact_matching_results(self):
        plan = planner.construct(self.core, self.base, self.head, self.changed)
        selected = self.result_rows(plan["test_ids"])
        full = self.result_rows(self.head)
        checked = oracle.validate(plan, self.model, self.base, self.head, self.changed, selected, full, 0, 0)
        self.assertEqual("PASS_PR53_ADVISORY_REBASE", checked["status"])

    def test_independent_verifier_catches_failure_in_unchanged_unselected_test(self):
        untouched_id = "OtherTest#test_full_only_fails"
        untouched = {"id": untouched_id, "file": "test/controllers/unrelated_test.rb"}
        baseline = {**self.base, untouched_id: untouched}
        head = {**self.head, untouched_id: untouched}
        plan = planner.construct(self.core, baseline, head, self.changed)
        selected = self.result_rows(plan["test_ids"])
        full = self.result_rows(head)
        full[untouched_id]["outcome"] = "failure"
        checked = oracle.validate(plan, self.model, baseline, head, self.changed,
                                  selected, full, 0, 1)
        self.assertEqual("FAIL_REBASE_PROOF", checked["status"])
        self.assertEqual([untouched_id], checked["missed_failures"])
        self.assertIn("Full-suite failures missed by the reduced run", checked["problems"])

    def test_independent_verifier_detects_assertion_difference(self):
        plan = planner.construct(self.core, self.base, self.head, self.changed)
        selected = self.result_rows(plan["test_ids"])
        full = self.result_rows(self.head)
        selected["ChangedTest#test_existing"]["assertions"] = 1
        checked = oracle.validate(plan, self.model, self.base, self.head, self.changed, selected, full, 0, 0)
        self.assertEqual("FAIL_REBASE_PROOF", checked["status"])
        self.assertEqual(["ChangedTest#test_existing"], checked["common_assertion_differences"])


if __name__ == "__main__":
    unittest.main()
