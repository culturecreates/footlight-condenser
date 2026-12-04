"""Isolated checks of PdA regression-tier safety; no Rails or database required."""
import hashlib
import pathlib
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'script/qa'))
import run_pda_regression as runner


class PdaRegressionTiersTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = pathlib.Path(self.temp.name)
        self.path = self.root / 'test/services/example_test.rb'
        self.path.parent.mkdir(parents=True)
        self.path.write_text('test original')
        self.original_hash = hashlib.sha256(self.path.read_bytes()).hexdigest()
        self.model = {'static_test_files': {'test/services/example_test.rb': self.original_hash}}

    def test_default_focused_tier_does_not_depend_on_stale_hierarchical_inventory(self):
        self.path.write_text('new test')
        plan = runner.build_plan('focused', [], model=self.model, root=self.root)
        self.assertEqual('focused', plan['tier'])
        self.assertIn('test/services/resource_lists/coordinated_refresh_test.rb', plan['paths'])

    def test_same_definitions_have_no_drift(self):
        self.assertEqual([], runner.inventory_drift(self.model, self.root))

    def test_added_or_modified_test_definitions_block_hierarchical_selection(self):
        self.path.write_text('new test')
        plan = runner.build_plan('hierarchical', ['app/services/resource_lists/event_dates_probe.rb'],
                                 model=self.model, root=self.root)
        self.assertEqual('blocked', plan['tier'])
        self.assertIn('test/services/example_test.rb', plan['fallback'])

    def test_drift_can_only_run_full_suite_after_explicit_opt_in(self):
        self.path.write_text('new test')
        plan = runner.build_plan('hierarchical', ['app/services/resource_lists/event_dates_probe.rb'],
                                 full_fallback=True, model=self.model, root=self.root)
        self.assertEqual('full', plan['tier'])
        self.assertEqual(runner.PATHS, plan['paths'])

    def test_unknown_code_dependency_blocks_instead_of_silently_omitting_tests(self):
        with patch.object(runner, 'select', return_value={
            'full_pipeline': True, 'reasons': ['unreviewed'], 'test_ids': ['T#test_a']}):
            plan = runner.build_plan('hierarchical', ['app/services/new.rb'], model=self.model, root=self.root)
        self.assertEqual('blocked', plan['tier'])

    def test_reviewed_selection_preserves_exact_ids_with_full_definition_loading(self):
        with patch.object(runner, 'select', return_value={
            'full_pipeline': False, 'reasons': ['reviewed'], 'test_ids': ['A#test_a', 'B#test_b']}):
            plan = runner.build_plan('hierarchical', ['app/services/known.rb'], model=self.model, root=self.root)
        self.assertEqual(2, plan['test_count'])
        self.assertIn('test/contracts/hierarchical_selection.rb', plan['paths'])
        self.assertIn('test/contracts/subsumption_results.rb', plan['paths'])

    def test_empty_changed_path_set_cannot_enable_hierarchical_selection(self):
        with self.assertRaises(ValueError):
            runner.build_plan('hierarchical', [], model=self.model, root=self.root)

    def test_missing_test_file_is_detected(self):
        self.path.unlink()
        self.assertEqual(['test/services/example_test.rb'], runner.inventory_drift(self.model, self.root))


    def test_reset_forwards_flag_and_custom_database_without_running_it_directly(self):
        with patch.object(runner.subprocess, 'run') as process:
            process.return_value.returncode = 0
            exit_code = runner.main(['--tier', 'focused', '--reset',
                                     '--db', 'footlight_condenser_example_test', '--pgport', '5433'])
        self.assertEqual(0, exit_code)
        command = process.call_args.args[0]
        self.assertEqual(['bash', 'script/run_local_tests.sh', '--reset', '--db',
                          'footlight_condenser_example_test', '--pgport', '5433', '--'], command[:8])
        self.assertEqual(runner.FOCUSED, command[8:])

    def test_normal_execution_does_not_forward_reset(self):
        with patch.object(runner.subprocess, 'run') as process:
            process.return_value.returncode = 0
            self.assertEqual(0, runner.main(['--tier', 'focused']))
        command = process.call_args.args[0]
        self.assertNotIn('--reset', command)
        self.assertEqual(['bash', 'script/run_local_tests.sh', '--'], command[:3])
        self.assertEqual(runner.FOCUSED, command[3:])

    def test_plan_only_cannot_reset_database(self):
        with patch.object(runner.subprocess, 'run') as process:
            self.assertEqual(0, runner.main(['--tier', 'focused', '--reset', '--plan-only']))
            process.assert_not_called()


if __name__ == '__main__':
    unittest.main()
