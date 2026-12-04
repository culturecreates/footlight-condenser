#!/usr/bin/env python3
"""Resumable advisory shadow comparisons. Existing full CI remains authoritative."""
import argparse
import contextlib
import fcntl
import hashlib
import json
import os
import pathlib
import signal
import subprocess
import tempfile
import time

from run_subsumption_retained_suite import PATHS
from select_hierarchical_clusters import select

ROOT = pathlib.Path(__file__).resolve().parents[2]
SOURCE_PATHS = ['app', 'test', 'script', 'config', 'db', 'lib', 'Gemfile', 'Gemfile.lock', 'package.json', 'yarn.lock', '.ruby-version']
NEW_ID = 'ShadowUnregisteredTest#test_new_failure_cannot_hide_behind_stale_selection'
CASES = {
    'cache': {'file': 'app/services/distillator/cache_index_query.rb', 'before': 'if filters[:hint].present?',
              'after': 'if false && filters[:hint].present?', 'test_file': 'test/services/distillator/cache_index_query_test.rb'},
    'health': {'file': 'app/services/health/configuration_readiness.rb',
               'before': 'pairing = @website.auto_pair_events? || @website.resource_list_language_mode == "bilingual"',
               'after': 'pairing = false # controlled readiness fault', 'test_file': 'test/services/health/configuration_readiness_test.rb'},
    'new-test': {'file': 'test/services/health/configuration_readiness_test.rb', 'before': 'require "test_helper"',
                 'after': 'require "test_helper"\nclass ShadowUnregisteredTest < ActiveSupport::TestCase\n  test("new failure cannot hide behind stale selection") { flunk "controlled new-test fault" }\nend\n',
                 'test_file': 'test/services/health/configuration_readiness_test.rb'}
}

def digest(data): return hashlib.sha256(data).hexdigest()
def encoded(value): return json.dumps(value, sort_keys=True, separators=(',', ':')).encode()
def load(path): return json.loads(path.read_text())
def git(root, *args): return subprocess.check_output(['git', *args], cwd=root)

def atomic_json(path, value):
    path = pathlib.Path(path); path.parent.mkdir(parents=True, exist_ok=True)
    handle = tempfile.NamedTemporaryFile(dir=path.parent, delete=False, prefix='.' + path.name, mode='wb')
    try:
        with handle:
            handle.write(encoded(value) + b'\n'); handle.flush(); os.fsync(handle.fileno())
        os.replace(handle.name, path)
    finally:
        if os.path.exists(handle.name): os.unlink(handle.name)

def static_tests(root):
    return {str(p.relative_to(root)): digest(p.read_bytes()) for p in (root/'test').rglob('*_test.rb')
            if not str(p.relative_to(root)).startswith('test/system/')}

def source_state(root, source):
    files = git(root, 'ls-tree', '-r', '--name-only', source, '--', *SOURCE_PATHS).decode().splitlines()
    if not files: raise ValueError('No source files in pinned commit')
    # Hash working bytes, not only the commit; catches temporary source/fixture edits.
    manifest = {name: digest((root/name).read_bytes()) for name in files}
    return {'fingerprint': digest(encoded(manifest)), 'files': manifest}

def clean_source(root, source):
    if git(root, 'diff', source, '--', *SOURCE_PATHS): raise ValueError('Source differs from published pinned commit; inspect before resuming')
    untracked = git(root, 'ls-files', '--others', '--exclude-standard', '--', *SOURCE_PATHS).decode().splitlines()
    untracked = [p for p in untracked if '__pycache__' not in pathlib.PurePosixPath(p).parts]
    if untracked: raise ValueError('Untracked source files: ' + str(untracked))
    return source_state(root, source)

def plan_for(model, root, changed):
    plan = select(model, changed)
    if static_tests(root) != model['static_test_files']:
        plan.update(full_pipeline=True, test_ids=[], selected_nodes=['pipeline'])
        plan['reasons'].append('Stale definitions: use unfiltered discovery, never an old named-ID filter')
    return plan

@contextlib.contextmanager
def mutation(root, case):
    path = root/case['file']; original = path.read_bytes()
    if original.decode().count(case['before']) != 1: raise ValueError('Fault anchor must occur exactly once')
    try:
        path.write_text(original.decode().replace(case['before'], case['after'], 1)); yield
    finally:
        path.write_bytes(original)
        if path.read_bytes() != original: raise RuntimeError('Mutation restoration failed')

def read_results(path):
    tests = load(path)['tests']
    if not tests or len(tests) != len({t['id'] for t in tests}): raise ValueError('Empty or duplicate runtime IDs')
    if any(t['outcome'] not in ('pass', 'skip', 'failure', 'error') for t in tests): raise ValueError('Unknown outcome')
    return tests

def verify_completed(directory, fingerprint):
    meta = load(directory/'step.json')
    if meta.get('status') != 'completed': return None
    if meta['fingerprint'] != fingerprint: raise ValueError('Completed step belongs to a different source/configuration/environment')
    for name, expected in meta['artifacts'].items():
        if digest((directory/name).read_bytes()) != expected: raise ValueError('Completed artifact changed: ' + name)
    tests = read_results(directory/'results.json')
    summary = load(directory/'summary.json')
    if set(summary['test_ids']) != {t['id'] for t in tests}: raise ValueError('Completed runtime ID evidence differs')
    return summary, tests

def compare(selected, full):
    a, at = selected; b, bt = full
    for key in ('source_commit', 'source_fingerprint', 'configuration_fingerprint'):
        if a[key] != b[key]: raise ValueError('Comparators differ: ' + key)
    left = {t['id']: t for t in at}; right = {t['id']: t for t in bt}
    failed = lambda ts: {i for i, t in ts.items() if t['outcome'] in ('failure', 'error')}
    missed = sorted(failed(right)-failed(left))
    losses = [i for i in left.keys() & right.keys() if left[i]['outcome'] == right[i]['outcome'] == 'pass'
              and left[i]['assertions'] < right[i]['assertions']]
    extra = sorted(left.keys()-right.keys())
    skips = sorted(i for i in left.keys() & right.keys() if (left[i]['outcome']=='skip') != (right[i]['outcome']=='skip'))
    return {'missed_failure_ids': missed, 'selected_only_failure_ids': sorted(failed(left)-failed(right)),
            'passing_assertion_losses': sorted(losses), 'selected_ids_absent_from_full': extra,
            'skip_disagreements': skips, 'full_failure_ids': sorted(failed(right)),
            'selected_failure_ids': sorted(failed(left)), 'detection_preserved': not (missed or losses or extra or skips)}

class Experiment:
    def __init__(self, root, source, db, port, output, model):
        self.root, self.source, self.db, self.port, self.output, self.model = root, source, db, port, output, model
        self.original = clean_source(root, source)
        version = lambda argv: subprocess.check_output(argv, cwd=root, text=True).strip()
        sql = "SELECT current_database(), current_user, current_setting('server_version'), (SELECT system_identifier FROM pg_control_system()), (SELECT oid FROM pg_database WHERE datname=current_database());"
        database = version(['psql', '-X', '-v', 'ON_ERROR_STOP=1', '-h', '127.0.0.1', '-p', str(port), '-U', os.environ.get('USER', 'agent'), '-d', db, '-At', '-c', sql])
        self.config = {'schema_version': 1, 'source_commit': source, 'source_fingerprint': self.original['fingerprint'],
            'model_sha256': digest(encoded(model)), 'guard': 'script/run_local_tests.sh', 'paths': PATHS,
            'database': database, 'port': port, 'schema_sha256': digest((root/'db/schema.rb').read_bytes()),
            'ruby': version(['ruby', '-v']), 'bundler': version(['bundle', '-v']), 'psql': version(['psql', '--version']),
            'node': version(['node', '--version']), 'seed': 20261204,
            'assets_sha256': {str(p.relative_to(root)):digest(p.read_bytes()) for p in sorted((root/'app/assets/builds').glob('*')) if p.is_file()},
            'runtime_options': {k:os.environ.get(k) for k in ('TZ','LANG','LC_ALL','RAILS_MAX_THREADS','BUNDLE_WITH','BUNDLE_WITHOUT')},
            'resolved_gems': version(['bundle','exec','ruby','-e','require "bundler"; puts Bundler.load.specs.map { |s| "#{s.name}=#{s.version}" }.sort']),
            'full_CI': 'unchanged; authoritative', 'data': 'ordinary synthetic test fixtures; no private replay'}
        self.config_id = digest(encoded(self.config)); output.mkdir(parents=True, exist_ok=True)
        if (output/'configuration.json').exists() and load(output/'configuration.json') != self.config:
            raise ValueError('Campaign configuration differs; choose a new output directory')
        atomic_json(output/'configuration.json', self.config)

    def run(self, name, selected=None):
        directory = self.output/name
        current = source_state(self.root, self.source)['fingerprint']
        specification = {'campaign': self.config_id, 'working_source': current, 'selected': sorted(selected) if selected is not None else None}
        fingerprint = digest(encoded(specification))
        if (directory/'step.json').exists():
            reused = verify_completed(directory, fingerprint)
            if reused:
                print(name + ': verified completed checkpoint reused', flush=True); return reused
            attempt = 1
            while directory.with_name(directory.name + '.interrupted-' + str(attempt)).exists(): attempt += 1
            directory.rename(directory.with_name(directory.name + '.interrupted-' + str(attempt)))
        directory.mkdir()
        extra = ['test/contracts/subsumption_results.rb', 'test/contracts/shadow_timing.rb']
        env = {k:v for k,v in os.environ.items() if k not in ('CONDENSER_AUDIT_RESULTS','CONDENSER_CLUSTER_SELECTION','CONDENSER_TEST_INVENTORY','CONDENSER_SHADOW_TIMING')}
        env.update(CONDENSER_AUDIT_RESULTS=str(directory/'results.json'), CONDENSER_SHADOW_TIMING=str(directory/'timing.json'))
        if selected is not None:
            if not selected: raise ValueError('Empty selection is never successful')
            atomic_json(directory/'selection.json', {'test_ids': sorted(selected)})
            env['CONDENSER_CLUSTER_SELECTION'] = str(directory/'selection.json'); extra.append('test/contracts/hierarchical_selection.rb')
        else:
            env['CONDENSER_TEST_INVENTORY'] = str(directory/'inventory.json'); extra.append('test/contracts/subsumption_inventory.rb')
        command = ['bash','script/run_local_tests.sh','--pghost','127.0.0.1','--pgport',str(self.port),'--db',self.db,'--'] + PATHS + extra + ['--seed',str(self.config['seed'])]
        meta = {'status': 'running', 'fingerprint': fingerprint, 'specification': specification, 'command': command,
                'source_commit': self.source, 'source_fingerprint': current, 'configuration_fingerprint': self.config_id,
                'definition_context': 'all normal suite files loaded; execution only filtered'}
        atomic_json(directory/'step.json', meta); started = time.monotonic()
        try:
            with (directory/'run.log').open('w') as log:
                ret = subprocess.run(command, cwd=self.root, env=env, stdout=log, stderr=subprocess.STDOUT)
            wall = time.monotonic()-started
            tests = read_results(directory/'results.json'); ids = {t['id'] for t in tests}
            if selected is not None and ids != set(selected): raise ValueError('Runtime selection differs from planned IDs')
            if selected is None and ids != {t['id'] for t in load(directory/'inventory.json')['tests']}: raise ValueError('Full results/discovery differ')
            if source_state(self.root,self.source)['fingerprint'] != current: raise ValueError('Source changed during run')
            failures = [t['id'] for t in tests if t['outcome'] in ('failure','error')]
            if bool(ret.returncode) != bool(failures): raise ValueError('Exit/report disagreement; boot errors are not detections')
            timing = load(directory/'timing.json')['tests']
            summary = {**{k:meta[k] for k in ('source_commit','source_fingerprint','configuration_fingerprint')},
                'exit': ret.returncode, 'test_ids': sorted(ids), 'tests': len(tests), 'assertions': sum(t['assertions'] for t in tests),
                'failures': failures, 'skips': [t['id'] for t in tests if t['outcome']=='skip'], 'wall_seconds': wall,
                'test_seconds': sum(t['seconds'] for t in tests),
                'setup_seconds': sum(v['setup_seconds'] or 0 for v in timing.values()),
                'other_overhead_seconds': max(0,wall-sum(t['seconds'] for t in tests))}
            atomic_json(directory/'summary.json', summary)
            artifacts = {p.name:digest(p.read_bytes()) for p in directory.iterdir() if p.is_file() and p.name!='step.json'}
            atomic_json(directory/'step.json', {**meta, 'status': 'completed', 'artifacts': artifacts})
            print(name + ': completed ' + str(len(tests)) + ' tests', flush=True); return summary, tests
        except BaseException as error:
            atomic_json(directory/'step.json', {**meta,'status':'interrupted','exception_type':type(error).__name__})
            raise

    def case(self, name):
        if name == 'control':
            result = self.run('control')
            if result[0]['exit'] or set(result[0]['test_ids']) != set(self.model['inventory_ids']): raise ValueError('Full control must pass with expected IDs')
            expected = dict(zip(self.model['inventory_ids'], self.model['baseline_assertions']))
            if any(t['assertions'] < expected[t['id']] for t in result[1]): raise ValueError('Control lost baseline assertions')
            atomic_json(self.output/'control-complete.json', {'status':'PASS','source_restored':clean_source(self.root,self.source)['fingerprint']==self.original['fingerprint']})
            return
        control_dir = self.output/'control'
        control_fp = digest(encoded({'campaign':self.config_id,'working_source':self.original['fingerprint'],'selected':None}))
        control = verify_completed(control_dir,control_fp)
        if not control or control[0]['exit']: raise ValueError('A verified passing full control for this source is required')
        case = CASES[name]
        with mutation(self.root,case):
            plan = plan_for(self.model,self.root,[case['file']]); atomic_json(self.output/(name+'-plan.json'),plan)
            full = self.run(name+'-full')
            selected = full if plan['full_pipeline'] else self.run(name+'-selected',set(plan['test_ids']))
            comparison = compare(selected,full)
            expected_ids = set(self.model['inventory_ids']) | ({NEW_ID} if name=='new-test' else set())
            if set(full[0]['test_ids']) != expected_ids: raise ValueError('Unexpected full runtime inventory')
            comparison.update(case=name,source_commit=self.source,configuration_fingerprint=self.config_id,
                full=full[0],selected=selected[0],identical_full_fallback_reused=plan['full_pipeline'],
                status='AWAITING_RESTORED_CONTROL' if comparison['detection_preserved'] and full[0]['failures'] else 'FAIL')
            if name=='new-test' and (not plan['full_pipeline'] or NEW_ID not in comparison['full_failure_ids']): comparison['status']='FAIL'
            atomic_json(self.output/(name+'-comparison.json'),comparison)
        restored = clean_source(self.root,self.source)['fingerprint']==self.original['fingerprint']
        restore_ids = set(self.model['file_test_ids'][case['test_file']])
        restored_control = self.run(name+'-restored',restore_ids)
        comparison.update(source_restored=restored,restored_control_passed=not restored_control[0]['exit'])
        if not restored or restored_control[0]['exit']: comparison['status']='FAIL'
        elif comparison['status']=='AWAITING_RESTORED_CONTROL': comparison['status']='PASS'
        atomic_json(self.output/(name+'-comparison.json'),comparison)
        print(name + ': ' + comparison['status'],flush=True)
        if comparison['status']!='PASS': raise ValueError('Comparison unresolved; inspect saved evidence')

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--case',choices=['control',*CASES],required=True)
    p.add_argument('--source-commit',required=True);p.add_argument('--db',required=True);p.add_argument('--pgport',type=int,required=True)
    p.add_argument('--output',type=pathlib.Path,required=True);a=p.parse_args()
    if os.environ.get('CONDENSER_AUDIT_FAULTS')!='1':p.error('Set CONDENSER_AUDIT_FAULTS=1; use an isolated worktree/database')
    # Publish source before execution. Exact hash must be advertised by this branch's remote.
    branch=git(ROOT,'branch','--show-current').decode().strip()
    git(ROOT,'fetch','--quiet','origin','refs/heads/'+branch+':refs/remotes/origin/'+branch)
    published='refs/remotes/origin/'+branch
    if subprocess.run(['git','merge-base','--is-ancestor',a.source_commit,published],cwd=ROOT).returncode:
        p.error('Pinned source must be a published ancestor on this feature branch')
    if git(ROOT,'diff',a.source_commit,published,'--',*SOURCE_PATHS):
        p.error('Published implementation changed; old source evidence cannot qualify the new implementation')
    def interrupted(*_):raise InterruptedError('Source mutation will be restored')
    signal.signal(signal.SIGTERM,interrupted)
    (ROOT/'tmp').mkdir(exist_ok=True)
    with (ROOT/'tmp/shadow-checkpoint.lock').open('a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        model=load(ROOT/'docs/qa/hierarchical-clusters/ci-selection-model.json')
        Experiment(ROOT,a.source_commit,a.db,a.pgport,a.output.resolve(),model).case(a.case)
if __name__=='__main__':main()
