#!/usr/bin/env python3
"""Opt-in PdA regression tiers. Stale selections never silently run or omit tests.

The focused tier is scoped, not a substitute for full CI. The hierarchical
tier reuses PR #49's reviewed model only while all underlying test definitions
match. A stale model requires explicit full fallback or a refreshed validation.
"""
import argparse
import hashlib
import json
import os
import pathlib
import subprocess
import sys

from run_subsumption_retained_suite import PATHS, ROOT
from select_hierarchical_clusters import select

MODEL = ROOT / 'docs/qa/hierarchical-clusters/ci-selection-model.json'
FOCUSED = [
    'test/services/resource_lists/coordinated_refresh_test.rb',
    'test/services/resource_lists/event_dates_probe_test.rb',
    'test/services/resource_lists/historical_exclusion_test.rb',
    'test/services/resource_lists/historical_backlog_sweep_test.rb',
    'test/jobs/historical_backlog_sweep_job_test.rb',
    'test/services/resource_lists/webpage_acquisition_test.rb',
    'test/services/resource_lists/saved_event_dates_test.rb',
    'test/services/resource_lists/dynamic_discovery_test.rb',
]


def inventory_drift(model, root=ROOT):
    actual = {str(path.relative_to(root)): hashlib.sha256(path.read_bytes()).hexdigest()
              for path in (root / 'test').rglob('*_test.rb')
              if not str(path.relative_to(root)).startswith('test/system/')}
    expected = model['static_test_files']
    return sorted(path for path in (actual.keys() | expected.keys())
                  if actual.get(path) != expected.get(path))


def build_plan(tier, changed, full_fallback=False, model=None, root=ROOT):
    if tier == 'focused':
        return {'tier': tier, 'paths': FOCUSED, 'test_count': None,
                'note': 'Scoped affected-contract checks; not full regression coverage'}
    if tier == 'full':
        return {'tier': tier, 'paths': PATHS, 'test_count': None,
                'note': 'Explicit unfiltered full suite'}
    if not changed:
        raise ValueError('Hierarchical selection requires --changed FILE (repeat per changed path)')
    model = model if model is not None else json.loads(MODEL.read_text())
    drift = inventory_drift(model, root)
    if drift:
        reason = 'Stale test inventory: ' + ', '.join(drift[:12]) + (' ...' if len(drift) > 12 else '')
        if full_fallback:
            return {'tier': 'full', 'paths': PATHS, 'test_count': None,
                    'fallback': reason, 'note': 'Explicit full-suite fallback on stale definitions'}
        return {'tier': 'blocked', 'test_count': None, 'fallback': reason,
                'note': 'No tests executed. Use focused or explicitly allow --full-fallback.'}
    selection = select(model, changed, level='leaf')
    if selection['full_pipeline']:
        reason = 'Unreviewed or shared change: ' + '; '.join(selection['reasons'])
        if full_fallback:
            return {'tier': 'full', 'paths': PATHS, 'test_count': None,
                    'fallback': reason, 'note': 'Explicit full-suite fallback on unknown dependencies'}
        return {'tier': 'blocked', 'test_count': None, 'fallback': reason,
                'note': 'No tests executed. Use focused or explicitly allow --full-fallback.'}
    selected = selection['test_ids']  # No unreviewed removal of existing tests.
    if not selected or len(selected) != len(set(selected)):
        raise ValueError('Invalid or empty selection')
    return {'tier': tier, 'paths': PATHS + ['test/contracts/hierarchical_selection.rb',
             'test/contracts/subsumption_results.rb'], 'test_ids': selected,
            'test_count': len(selected), 'reasons': selection['reasons'],
            'note': 'Advisory selection: full definition context; selected methods execute'}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tier', choices=['focused', 'hierarchical', 'full'], default='focused')
    parser.add_argument('--changed', action='append', default=[], metavar='REPO_PATH')
    parser.add_argument('--db', help='Optional disposable branch _test DB')
    parser.add_argument('--pgport', help='Optional local PostgreSQL port (default: 5433)')
    parser.add_argument('--reset', action='store_true',
                        help='DESTRUCTIVE: recreate only the selected local branch _test database')
    parser.add_argument('--plan-only', action='store_true')
    parser.add_argument('--full-fallback', action='store_true',
                        help='Explicitly authorize full tests if selection cannot be validated')
    parser.add_argument('--output', type=pathlib.Path,
                        help='New artifact directory, required for hierarchical execution')
    args = parser.parse_args(argv)
    try:
        plan = build_plan(args.tier, args.changed, args.full_fallback)
    except (ValueError, OSError, KeyError) as error:
        parser.error(str(error))
    print(json.dumps({k: v for k, v in plan.items() if k != 'test_ids'}, indent=2), flush=True)
    if plan['tier'] == 'blocked':
        return 3
    if args.plan_only:
        return 0
    cmd = ['bash', 'script/run_local_tests.sh']
    if args.reset:
        cmd.append('--reset')
    if args.db:
        cmd += ['--db', args.db]
    if args.pgport:
        cmd += ['--pgport', args.pgport]
    cmd += ['--'] + plan['paths']
    env = os.environ.copy()
    if plan['tier'] == 'hierarchical':
        if not args.output:
            parser.error('--output is required for hierarchical execution')
        if args.output.exists():
            parser.error('--output must be a new directory; existing results are immutable')
        args.output.mkdir(parents=True, mode=0o700)
        output = args.output.resolve()
        (output / 'selection.json').write_text(json.dumps({'test_ids': plan['test_ids']}) + '\n')
        env['CONDENSER_CLUSTER_SELECTION'] = str(output / 'selection.json')
        env['CONDENSER_AUDIT_RESULTS'] = str(output / 'results.json')
    process = subprocess.run(cmd, cwd=ROOT, env=env)
    if plan['tier'] == 'hierarchical':
        rows = json.loads((args.output / 'results.json').read_text())['tests']
        actual = [row['id'] for row in rows]
        if len(actual) != len(set(actual)) or set(actual) != set(plan['test_ids']):
            raise RuntimeError('Observed runtime test IDs differ from approved selection')
    return process.returncode


if __name__ == '__main__':
    sys.exit(main())
