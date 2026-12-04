#!/usr/bin/env python3
"""Read-only, fail-closed inventory delta for PdA hierarchical-model reconstruction.

Creates review evidence only. Never rewrites or qualifies the active CI selection model.
"""
import argparse
import hashlib
import json
import pathlib
import re
import subprocess

from run_subsumption_retained_suite import ROOT

MODEL = ROOT / 'docs/qa/hierarchical-clusters/ci-selection-model.json'
SUMMARY = re.compile(r'(\d+) runs, (\d+) assertions, 0 failures, 0 errors, (\d+) skips')
HEX = re.compile(r'[0-9a-f]{64}\Z')


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def test_files(root):
    return {str(p.relative_to(root)): digest(p) for p in (root / 'test').rglob('*_test.rb')
            if not str(p.relative_to(root)).startswith('test/system/')}


def validate_inventory(inventory, root):
    if inventory.get('schema_version') != 1 or inventory.get('collection') != 'runtime_discovery_without_execution':
        raise ValueError('Expected an actual, schema-v1 runtime discovery inventory')
    records = inventory.get('tests')
    if not isinstance(records, list) or not records:
        raise ValueError('Inventory has no discovered tests')
    seen = set()
    for item in records:
        identity = item.get('id')
        filename = item.get('file')
        sha = item.get('source_sha256')
        if identity != f"{item.get('suite')}#{item.get('method')}" or not identity or identity in seen:
            raise ValueError(f'Duplicate or invalid runtime test ID: {identity}')
        seen.add(identity)
        if not isinstance(filename, str) or not filename.startswith('test/') or '..' in pathlib.PurePosixPath(filename).parts:
            raise ValueError(f'Unsafe or external test source: {filename}')
        if not isinstance(sha, str) or not HEX.fullmatch(sha):
            raise ValueError(f'Missing source digest for {identity}')
        source = root / filename
        if not source.is_file() or not source.resolve().is_relative_to(root.resolve()) or digest(source) != sha:
            raise ValueError(f'Test source changed since inventory collection: {filename}')
    return records


def reconcile(model, inventory, root):
    records = validate_inventory(inventory, root)
    old_ids = set(model['inventory_ids'])
    new_by_id = {item['id']: item for item in records}
    new_ids = set(new_by_id)
    old_files = {test_id: path for path, ids in model['file_test_ids'].items() for test_id in ids}
    old_clusters = {test_id: sorted(c for c, ids in model['cluster_test_ids'].items() if test_id in ids)
                    for test_id in old_ids}
    current_files = test_files(root)
    previous_files = model['static_test_files']
    drift = sorted(name for name in current_files.keys() | previous_files.keys()
                   if current_files.get(name) != previous_files.get(name))
    suggestions = {}
    for cluster in model['clusters']:
        for name in cluster['workflow_files']:
            suggestions.setdefault(name, set()).add(cluster['id'])
    for path, ids in model['file_test_ids'].items():
        suggestions.setdefault(path, set()).update(c for test_id in ids for c in old_clusters.get(test_id, []))
    added = [{'id': test_id, 'file': new_by_id[test_id]['file'],
              'candidate_clusters': sorted(suggestions.get(new_by_id[test_id]['file'], ())),
              'review_status': 'unreviewed'} for test_id in sorted(new_ids - old_ids)]
    removed = [{'id': test_id, 'file': old_files.get(test_id),
                'previous_clusters': old_clusters.get(test_id, []),
                'review_status': 'unreviewed'} for test_id in sorted(old_ids - new_ids)]
    return {'status': 'unqualified_reconstruction_evidence', 'active_model_modified': False,
            'previous_count': len(old_ids), 'current_count': len(new_ids), 'added_count': len(added),
            'removed_count': len(removed), 'added': added, 'removed': removed,
            'stale_test_files': drift, 'current_test_file_count': len(current_files),
            'qualification_gaps': ['review every added, removed, and modified test contract',
                                   'recollect source-to-test execution observations on the current commit',
                                   'rebuild cluster and scenario memberships without assuming subsumption',
                                   'validate selection against controlled PdA lifecycle faults',
                                   'retain private PdA/Cogeco and RDF-parity release gates']}


def validate_baseline(root, commit_file, exit_file, log_file, expected):
    head = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip()
    baseline = commit_file.read_text().strip()
    if not re.fullmatch(r'[0-9a-f]{40}', baseline):
        raise ValueError('Full-suite commit is not a full Git SHA')
    if subprocess.run(['git', 'merge-base', '--is-ancestor', baseline, head], cwd=root).returncode:
        raise ValueError('Full-suite evidence is not an ancestor of current HEAD')
    changed = subprocess.check_output(['git', 'diff', '--name-only', baseline, head], cwd=root, text=True).splitlines()
    permitted = {'script/qa/reconcile_pda_hierarchical_inventory.py',
                 'test/scripts/reconcile_pda_hierarchical_inventory_test.py',
                 'docs/qa/pda-regression-tiers.md'}
    if set(changed) - permitted:
        raise ValueError('Application or Rails-test source changed since the full-suite baseline')
    dirty = subprocess.check_output(['git', 'status', '--porcelain', '--untracked-files=no',
                                     '--', 'app', 'test', 'config', 'db'], cwd=root, text=True)
    if dirty.strip():
        raise ValueError('Tracked application or test sources have uncommitted changes')
    if exit_file.read_text().strip() != '0':
        raise ValueError('Full-suite execution did not exit successfully')
    summary = SUMMARY.findall(log_file.read_text(errors='replace'))
    if len(summary) != 1:
        raise ValueError('Expected exactly one passing full-suite summary')
    runs, assertions, skips = map(int, summary[0])
    if runs != expected or assertions == 0:
        raise ValueError('Full-suite run count differs from the discovered test inventory')
    return {'baseline_commit': baseline, 'current_head': head, 'audit_only_changes_since_baseline': changed,
            'runs': runs, 'assertions': assertions, 'skips': skips,
            'full_log_sha256': digest(log_file), 'exit_file_sha256': digest(exit_file)}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--inventory', type=pathlib.Path, required=True)
    parser.add_argument('--baseline-commit', type=pathlib.Path, required=True)
    parser.add_argument('--baseline-exit', type=pathlib.Path, required=True)
    parser.add_argument('--baseline-log', type=pathlib.Path, required=True)
    parser.add_argument('--output', type=pathlib.Path, required=True)
    args = parser.parse_args(argv)
    if args.output.exists():
        parser.error('Output must be a new directory: prior audit evidence is immutable')
    try:
        model = json.loads(MODEL.read_text())
        inventory = json.loads(args.inventory.read_text())
        report = reconcile(model, inventory, ROOT)
        report['provenance'] = {'model_sha256': digest(MODEL), 'inventory_sha256': digest(args.inventory),
                                **validate_baseline(ROOT, args.baseline_commit, args.baseline_exit,
                                                    args.baseline_log, report['current_count'])}
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        parser.error(str(exc))
    args.output.mkdir(parents=True, mode=0o700)
    (args.output / 'inventory-reconciliation.json').write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps({k: report[k] for k in ('status', 'previous_count', 'current_count', 'added_count',
                                             'removed_count', 'stale_test_files', 'qualification_gaps')}, indent=2))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
