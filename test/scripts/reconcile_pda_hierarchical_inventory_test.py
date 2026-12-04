"""Offline contract tests for read-only hierarchical inventory reconciliation."""
import hashlib
import pathlib
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'script/qa'))
from reconcile_pda_hierarchical_inventory import reconcile, validate_inventory, validate_baseline


def sha(data):
    return hashlib.sha256(data.encode()).hexdigest()


class ReconcilePdaHierarchicalInventoryTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = pathlib.Path(self.temp.name)
        self.folder = self.root / 'test/services'
        self.folder.mkdir(parents=True)
        self.old_file = 'test/services/example_test.rb'
        self.new_file = 'test/services/next_test.rb'
        (self.root / self.old_file).write_text('new version')
        (self.root / self.new_file).write_text('next')
        self.old_id = 'ExampleTest#test_old'
        self.new_id = 'NextTest#test_new'
        self.model = {'inventory_ids': [self.old_id],
                      'file_test_ids': {self.old_file: [self.old_id]},
                      'cluster_test_ids': {'H': [self.old_id]},
                      'clusters': [{'id': 'H', 'workflow_files': [self.old_file, self.new_file]}],
                      'static_test_files': {self.old_file: sha('old version')}}
        self.inventory = {'schema_version': 1, 'collection': 'runtime_discovery_without_execution',
                          'tests': [{'id': self.new_id, 'suite': 'NextTest', 'method': 'test_new',
                                     'file': self.new_file, 'source_sha256': sha('next')}]}

    def test_delta_is_unqualified_and_does_not_change_input_model(self):
        before = repr(self.model)
        report = reconcile(self.model, self.inventory, self.root)
        self.assertEqual((1, 1, 1, 1), tuple(report[k] for k in
                         ('previous_count', 'current_count', 'added_count', 'removed_count')))
        self.assertEqual([self.new_id], [x['id'] for x in report['added']])
        self.assertEqual(['H'], report['added'][0]['candidate_clusters'])
        self.assertEqual([self.old_id], [x['id'] for x in report['removed']])
        self.assertEqual([self.old_file, self.new_file], report['stale_test_files'])
        self.assertEqual('unqualified_reconstruction_evidence', report['status'])
        self.assertFalse(report['active_model_modified'])
        self.assertEqual(before, repr(self.model))

    def test_rejects_fabricated_runtime_inventory(self):
        self.inventory['collection'] = 'manual'
        with self.assertRaisesRegex(ValueError, 'runtime discovery'):
            validate_inventory(self.inventory, self.root)

    def test_rejects_duplicate_ids(self):
        self.inventory['tests'].append(self.inventory['tests'][0].copy())
        with self.assertRaisesRegex(ValueError, 'Duplicate'):
            validate_inventory(self.inventory, self.root)

    def test_rejects_modified_test_source(self):
        (self.root / self.new_file).write_text('unrecorded edit')
        with self.assertRaisesRegex(ValueError, 'changed since inventory'):
            validate_inventory(self.inventory, self.root)

    def test_rejects_unsafe_test_source(self):
        self.inventory['tests'][0]['file'] = 'test/../../private.rb'
        with self.assertRaisesRegex(ValueError, 'Unsafe'):
            validate_inventory(self.inventory, self.root)

    def test_rejects_missing_source_hash(self):
        self.inventory['tests'][0]['source_sha256'] = None
        with self.assertRaisesRegex(ValueError, 'Missing source digest'):
            validate_inventory(self.inventory, self.root)

    def test_rejects_invalid_runtime_identity(self):
        self.inventory['tests'][0]['id'] = 'WrongTest#test_new'
        with self.assertRaisesRegex(ValueError, 'invalid runtime test ID'):
            validate_inventory(self.inventory, self.root)


    def test_green_baseline_remains_valid_with_audit_only_commit(self):
        repo = self.root
        subprocess.run(['git', 'init', '-q'], cwd=repo, check=True)
        subprocess.run(['git', '-c', 'user.email=qa@example.org', '-c', 'user.name=QA',
                        'add', '--all'], cwd=repo, check=True)
        subprocess.run(['git', '-c', 'user.email=qa@example.org', '-c', 'user.name=QA',
                        'commit', '-qm', 'green baseline'], cwd=repo, check=True)
        baseline = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=repo, text=True).strip()
        audit = repo / 'script/qa/reconcile_pda_hierarchical_inventory.py'
        audit.parent.mkdir(parents=True)
        audit.write_text('audit only')
        subprocess.run(['git', 'add', '--all'], cwd=repo, check=True)
        subprocess.run(['git', '-c', 'user.email=qa@example.org', '-c', 'user.name=QA',
                        'commit', '-qm', 'audit only'], cwd=repo, check=True)
        commit_file, exit_file, log_file = (repo / name for name in ('commit.txt', 'exit.txt', 'log.txt'))
        commit_file.write_text(baseline + '\n')
        exit_file.write_text('0\n')
        log_file.write_text('3440 runs, 21905 assertions, 0 failures, 0 errors, 1 skips\n')
        proven = validate_baseline(repo, commit_file, exit_file, log_file, 3440)
        self.assertEqual(baseline, proven['baseline_commit'])
        self.assertEqual(3440, proven['runs'])
        self.assertEqual(['script/qa/reconcile_pda_hierarchical_inventory.py'],
                         proven['audit_only_changes_since_baseline'])
        with self.assertRaisesRegex(ValueError, 'run count differs'):
            validate_baseline(repo, commit_file, exit_file, log_file, 3452)
        (repo / self.old_file).write_text('local uncommitted change')
        with self.assertRaisesRegex(ValueError, 'uncommitted'):
            validate_baseline(repo, commit_file, exit_file, log_file, 3440)

    def test_failing_full_suite_receipt_is_rejected(self):
        with self.assertRaisesRegex(ValueError, 'did not exit successfully'):
            from unittest.mock import patch
            with patch('reconcile_pda_hierarchical_inventory.subprocess.check_output',
                       side_effect=['a'*40, '', '']):
                with patch('reconcile_pda_hierarchical_inventory.subprocess.run') as cmd:
                    cmd.return_value.returncode = 0
                    commit_file = self.root / 'commit.txt'
                    exit_file = self.root / 'exit.txt'
                    log_file = self.root / 'log.txt'
                    commit_file.write_text('a'*40)
                    exit_file.write_text('1')
                    log_file.write_text('3440 runs, 21905 assertions, 0 failures, 0 errors, 1 skips')
                    validate_baseline(self.root, commit_file, exit_file, log_file, 3440)


if __name__ == '__main__':
    unittest.main()
