import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import warnings

SCRIPT = Path(__file__).resolve().parents[2] / "script/ci/rails_run_report.py"
sys.path.insert(0, str(SCRIPT.parent))
import rails_run_report as report

GOOD_LOG = '''
Finished in 180.022259s, 18.7588 runs/s, 119.3297 assertions/s.
3377 runs, 21482 assertions, 0 failures, 0 errors, 1 skips
Line Coverage: 91.63% (26053 / 28432)
Branch Coverage: 74.45% (11703 / 15720)
'''


class RailsReportTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.repo = self.root / 'repo'
        self.repo.mkdir()
        subprocess.run(['git', 'init', '-q', str(self.repo)], check=True)
        p = self.repo / 'test/services/one_test.rb'
        p.parent.mkdir(parents=True)
        p.write_text('test one')
        subprocess.run(['git', '-C', str(self.repo), 'add', '.'], check=True)
        subprocess.run(['git', '-C', str(self.repo), '-c', 'user.email=x@localhost', '-c', 'user.name=X', 'commit', '-qm', 'baseline'], check=True)
        self.ci = self.root / 'tmp/ci'
        self.ci.mkdir(parents=True)
        (self.ci / 'full-rails.log').write_text(GOOD_LOG)
        (self.ci / 'exit-code.txt').write_text('0\n')
        (self.ci / 'source-commit.txt').write_text(report.git(self.repo, 'rev-parse', 'HEAD') + '\n')
        (self.ci / 'manual-trigger-ref.txt').write_text('refs/tags/ci/manual-rails/trial-2\n')

    def test_script_compiles_without_syntax_warnings(self):
        with warnings.catch_warnings():
            warnings.simplefilter("error", SyntaxWarning)
            compile(SCRIPT.read_text(), str(SCRIPT), "exec")

    def test_green_report_and_inventory(self):
        data = report.generate(self.repo, self.ci)
        self.assertEqual('passed', data['status'])
        self.assertEqual(3377, data['counts']['runs'])
        self.assertEqual(21482, data['counts']['assertions'])
        self.assertEqual(180.022259, data['duration_seconds'])
        self.assertEqual(74.45, data['coverage']['branch']['percent'])
        self.assertEqual(1, len(data['test_files']))
        self.assertEqual('refs/tags/ci/manual-rails/trial-2', data['trigger_ref'])
        self.assertIn('No tests were selected', report.report_markdown(data))

    def test_failing_exit_does_not_claim_pass(self):
        (self.ci / 'exit-code.txt').write_text('1')
        self.assertEqual('failed', report.generate(self.repo, self.ci)['status'])

    def test_mismatched_zero_exit_with_error_fails(self):
        (self.ci / 'full-rails.log').write_text(GOOD_LOG.replace('0 failures, 0 errors', '0 failures, 2 errors'))
        d = report.generate(self.repo, self.ci)
        self.assertEqual('failed', d['status'])
        self.assertTrue(any('exited 0' in s for s in d['problems']))

    def test_missing_summary_fails_closed(self):
        (self.ci / 'full-rails.log').write_text('ruby failed before Rails test discovery')
        self.assertEqual('incomplete', report.generate(self.repo, self.ci)['status'])

    def test_missing_receipt_fails_closed(self):
        (self.ci / 'exit-code.txt').unlink()
        with self.assertRaisesRegex(ValueError, 'Missing'):
            report.generate(self.repo, self.ci)

    def test_mismatch_source_sha_rejected(self):
        (self.ci / 'source-commit.txt').write_text('a' * 40)
        with self.assertRaisesRegex(ValueError, 'Source SHA mismatch'):
            report.generate(self.repo, self.ci)

    def test_file_delta_nonblocking(self):
        before = report.generate(self.repo, self.ci)
        (self.repo / 'test/services/one_test.rb').write_text('test two')
        (self.repo / 'test/services/new_test.rb').write_text('new')
        subprocess.run(['git', '-C', str(self.repo), 'add', '.'], check=True)
        # Do not commit. The old recorded source SHA must stay pinned. No test source edits in actual CI runs.
        curr = report.test_inventory(self.repo)
        delta = report.compare(before, {'test_files': curr})
        self.assertEqual(['test/services/one_test.rb'], delta['modified'])
        self.assertEqual(['test/services/new_test.rb'], delta['added'])
        self.assertEqual([], delta['removed'])

    def test_cli_can_compare_prior_report(self):
        first = report.generate(self.repo, self.ci)
        prior = self.root / 'previous.json'
        prior.write_text(json.dumps(first))
        out = subprocess.run([sys.executable, str(SCRIPT), '--repo', str(self.repo), '--ci-dir', str(self.ci),
                              '--previous', str(prior)], capture_output=True, text=True)
        self.assertEqual(0, out.returncode, out.stderr)
        self.assertEqual({'added': [], 'modified': [], 'removed': []},
                         json.loads((self.ci / 'report.json').read_text())['test_file_delta'])

    def test_bad_previous_report_is_rejected(self):
        curr = report.generate(self.repo, self.ci)
        with self.assertRaisesRegex(ValueError, 'schema_version'):
            report.compare({'schema_version': 3, 'test_files': {}}, curr)

    def test_cli_writes_reusable_json_and_summary(self):
        out = subprocess.run([sys.executable, str(SCRIPT), '--repo', str(self.repo), '--ci-dir', str(self.ci),
                              '--github-summary', str(self.root/'github-summary.md')], capture_output=True, text=True)
        self.assertEqual(0, out.returncode, out.stderr)
        loaded = json.loads((self.ci/'report.json').read_text())
        self.assertEqual('passed', loaded['status'])
        self.assertIn('3377', (self.root/'github-summary.md').read_text())


if __name__ == '__main__':
    unittest.main()
