#!/usr/bin/env python3
"""Runtime-ID incremental union; policy is supplied, never a fixed-size core."""
import argparse,fnmatch,json,pathlib
from regression_evidence import atomic,git,inventory,read,sha,packed

def read_policy(repo,source,path):
    if pathlib.PurePosixPath(path).is_absolute() or '..' in pathlib.PurePosixPath(path).parts:raise ValueError('Unsafe policy path')
    return json.loads(git(repo,'show',source+':'+path))

def delta(repo,base,head,overlay=()):
    raw=git(repo,'diff','--no-renames','--name-status','-z',base,head).decode().split('\0');changed={}
    for i in range(0,len(raw)-1,2):changed[raw[i+1]]=raw[i]
    changed.update({path:'M' for path in overlay})
    return changed

def construct(policy,base,head,changes,base_files):
    match=lambda path,patterns:any(fnmatch.fnmatchcase(path,p) for p in patterns)
    core={i for i,row in base.items() if any(match(p,policy['reviewed_test_patterns']) for p in row['definition_files'])}
    new=set(head)-set(base);removed=set(base)-set(head)
    changed_tests={p for p in changes if p.startswith('test/') and p.endswith('_test.rb')}
    affected={i for i,row in head.items() if set(row['definition_files']) & changed_tests}
    reasons=[]
    if removed:reasons.append('Removed/renamed runtime definitions require full qualification')
    for path,status in changes.items():
        if match(path,policy['documentation_patterns']):continue
        if path in changed_tests:
            if status!='M' and status!='A':reasons.append('Removed/renamed test file: '+path)
            if path.startswith('test/system/'):reasons.append('Browser tests require independent qualification: '+path)
            if status!='D' and not any(path in row['definition_files'] for row in head.values()):reasons.append('Unresolved test-definition ownership: '+path)
            continue
        if status!='M' or path not in base_files or not match(path,policy['owned_source_patterns']):
            reasons.append('Unknown/new/shared dependency: '+path)
    if not core:reasons.append('No reviewed baseline runtime coverage')
    selected=(core & set(head)) | new | affected
    if not selected:reasons.append('Empty selection')
    return {'schema_version':1,'mode':'blocked' if reasons else 'incremental','test_ids':sorted(selected),
      'retained_core_ids':sorted(core),'new_test_ids':sorted(new),'removed_test_ids':sorted(removed),
      'changed_test_files':sorted(changed_tests),'changed_file_test_ids':sorted(affected),
      'changes':changes,'reasons':reasons,'scope':'advisory; full Rails gate remains authoritative'}

def build(repo,base_sha,head_sha,base_dir,head_dir,policy,overlay=(),policy_path="config/ci/incremental_regression.json"):
    if read_policy(repo,head_sha,policy_path)!=policy:raise ValueError('Policy is not the pinned candidate policy')
    base=inventory(base_dir,repo,base_sha);head=inventory(head_dir,repo,head_sha)
    if git(repo,'merge-base',base_sha,head_sha).decode().strip()!=base_sha:raise ValueError('Baseline must be an ancestor')
    changes=delta(repo,base_sha,head_sha,overlay)
    base_files=set(git(repo,'ls-tree','-r','--name-only',base_sha).decode().splitlines())
    result=construct(policy,base,head,changes,base_files)
    result.update(base_sha=base_sha,head_sha=head_sha,policy_path=policy_path,policy_sha256=sha(packed(policy)),
      baseline_inventory_sha256=sha((base_dir/'inventory.json').read_bytes()),head_inventory_sha256=sha((head_dir/'inventory.json').read_bytes()))
    return result
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    for name in ['repo','baseline','candidate','policy','output']:p.add_argument('--'+name,type=pathlib.Path,required=True)
    p.add_argument('--base-sha',required=True);p.add_argument('--head-sha',required=True);a=p.parse_args()
    if a.output.exists():p.error('Evidence is immutable')
    atomic(a.output,build(a.repo,a.base_sha,a.head_sha,a.baseline,a.candidate,read(a.policy)))
