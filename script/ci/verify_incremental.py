#!/usr/bin/env python3
"""Independent oracle. Does not import/call the selection planner."""
import argparse,fnmatch,pathlib,json
from regression_evidence import atomic,git,inventory,read,rows,sha,packed,verify_artifacts,verify_source

def independently_expected(policy,baseline,candidate,changes,base_files):
    reviewed=set()
    for identity,item in baseline.items():
        for path in item['definition_files']:
            if any(fnmatch.fnmatchcase(path,pattern) for pattern in policy['reviewed_test_patterns']):reviewed.add(identity)
    introduced=set(candidate).difference(baseline)
    changed_definitions={path for path in changes if path.startswith('test/') and path.endswith('_test.rb')}
    impacted=set()
    for identity,item in candidate.items():
        for path in changed_definitions:
            if path in item['definition_files']:impacted.add(identity)
    unsafe=bool(set(baseline).difference(candidate)) or not reviewed
    for path,change in changes.items():
        if any(fnmatch.fnmatchcase(path,p) for p in policy['documentation_patterns']):continue
        if path in changed_definitions:
            unsafe |= change not in ('A','M') or path.startswith('test/system/')
            unsafe |= change!='D' and not any(path in item['definition_files'] for item in candidate.values())
        else:unsafe |= change!='M' or path not in base_files or not any(fnmatch.fnmatchcase(path,p) for p in policy['owned_source_patterns'])
    return (reviewed.intersection(candidate)|introduced|impacted),unsafe,reviewed,introduced,impacted

def validate(plan,expected,unsafe,baseline,candidate,selected,full,selected_exit,full_exit,fault=False):
    problems=[]
    if plan.get('mode') not in ('full','incremental'):problems.append('Invalid execution mode')
    if len(plan.get('test_ids',[]))!=len(set(plan.get('test_ids',[]))):problems.append('Duplicate planned IDs')
    if unsafe and plan['mode']!='full':problems.append('Unsafe dependencies did not trigger explicitly authorized full execution')
    actual_expected=set(candidate) if plan['mode']=='full' else expected
    if set(plan['test_ids'])!=actual_expected:problems.append('Planner IDs disagree with independent union')
    if set(selected)!=actual_expected:problems.append('Actual selected runtime IDs differ')
    if set(full)!=set(candidate):problems.append('Full runtime IDs differ from candidate discovery')
    mismatches=[]
    for identity in selected.keys()&full.keys():
        if any(selected[identity].get(k)!=full[identity].get(k) for k in ('outcome','assertions','failure_classes','skip_classes','skip_reason_sha256')):mismatches.append(identity)
    if mismatches:problems.append('Outcomes/assertions/failure or skip classifications differ')
    failed=lambda data:{i for i,r in data.items() if r['outcome'] in ('failure','error')}
    missed=failed(full)-failed(selected)
    if missed:problems.append('Full-suite failures missed by selected execution')
    for name,data,code in [('selected',selected,selected_exit),('full',full,full_exit)]:
        if code not in (0,1) or bool(code)!=bool(failed(data)):problems.append(name+' exit/outcome inconsistency')
        if any(r.get('outcome') not in ('pass','skip','failure','error') or not isinstance(r.get('assertions'),int) or r['assertions']<0 for r in data.values()):problems.append(name+' invalid result row')
    if not fault and (selected_exit or full_exit or failed(full) or failed(selected)):problems.append('Both control suites must pass; baseline failures are not forgiven')
    if fault and not failed(full):problems.append('Fault survived authoritative full execution')
    reduced=plan['mode']=='incremental' and len(actual_expected)<len(candidate)
    success='PASS_FAULT_DETECTION' if fault else 'PASS_ADVISORY_COMPARISON' if reduced else 'PASS_FULL_FALLBACK_ONLY'
    return {'status':success if not problems else 'FAIL_INDEPENDENT_VERIFICATION',
      'incremental_qualified':not problems and reduced,'removed_runtime_ids':sorted(set(baseline)-set(candidate)),
      'retirement_review_required':bool(set(baseline)-set(candidate)),
      'problems':problems,'selected_count':len(selected),'full_count':len(full),'expected_selected_count':len(actual_expected),
      'common_differences':sorted(mismatches),'missed_failures':sorted(missed),'selected_failures':sorted(failed(selected)),
      'full_failures':sorted(failed(full)),'full_passed':not full_exit and not failed(full),'scope':'Only the exact source/configuration tested; full CI stays authoritative'}

def check(repo,base_sha,head_sha,base_dir,head_dir,policy,plan,selected_dir,full_dir,fault=False):
    policy_path=plan.get('policy_path','')
    if not policy_path or pathlib.PurePosixPath(policy_path).is_absolute() or '..' in pathlib.PurePosixPath(policy_path).parts:raise ValueError('Unsafe policy receipt')
    if json.loads(git(repo,'show',head_sha+':'+policy_path))!=policy:raise ValueError('Policy differs from pinned source')
    base=inventory(base_dir,repo,base_sha);head=inventory(head_dir,repo,head_sha)
    # Independently obtain Git status, rather than trusting planner changes.
    names=git(repo,'diff','--no-renames','--name-only','-z',base_sha,head_sha).decode().split('\0');changes={}
    for path in filter(None,names):
        before=git(repo,'ls-tree',base_sha,'--',path);after=git(repo,'ls-tree',head_sha,'--',path)
        changes[path]='M' if before and after else 'D' if before else 'A'
    sr=verify_artifacts(selected_dir);fr=verify_artifacts(full_dir)
    for path in sr.get('overlay',{}):changes[path]='M'
    if plan['base_sha']!=base_sha or plan['head_sha']!=head_sha or plan['policy_sha256']!=sha(packed(policy)):raise ValueError('Plan source/policy mismatch')
    if plan['baseline_inventory_sha256']!=sha((base_dir/'inventory.json').read_bytes()) or plan['head_inventory_sha256']!=sha((head_dir/'inventory.json').read_bytes()):raise ValueError('Plan inventory fingerprint mismatch')
    for receipt in [sr,fr]:
        verify_source(repo,receipt)
        if receipt['source_sha']!=head_sha or receipt['kind'] not in ('selected','full'):raise ValueError('Execution source/kind mismatch')
    if sr['kind']!='selected' or fr['kind']!='full':raise ValueError('Wrong independent execution kinds')
    for key in ('source_digest','source_files','overlay','contract_sha256'):
        if sr[key]!=fr[key]:raise ValueError('Different selected/full source or measurement contract')
    for receipt in [sr,fr]:
        if receipt['contract_sha256']!=read(head_dir/'receipt.json')['contract_sha256']:raise ValueError('Execution/discovery measurement contract changed')
    left_env={k:v for k,v in sr['environment'].items() if k not in ('database','database_identity')}
    right_env={k:v for k,v in fr['environment'].items() if k not in ('database','database_identity')}
    if left_env!=right_env:raise ValueError('Different selected/full runtime configuration')
    if sr['environment']['database_identity']==fr['environment']['database_identity']:raise ValueError('Independent controls must use separate disposable databases')
    base_files=set(git(repo,'ls-tree','-r','--name-only',base_sha).decode().splitlines())
    expected,unsafe,core,new,affected=independently_expected(policy,base,head,changes,base_files)
    if plan.get('changes')!=changes or set(plan['retained_core_ids'])!=core or set(plan['new_test_ids'])!=new or set(plan['changed_file_test_ids'])!=affected:raise ValueError('Planner metadata differs from independently reconstructed inputs')
    if plan['mode']=='full' and not plan.get('full_fallback_authorized'):raise ValueError('Full fallback was not explicitly authorized')
    result=validate(plan,expected,unsafe,base,head,rows(read(selected_dir/'results.json')),rows(read(full_dir/'results.json')),sr['exit'],fr['exit'],fault)
    unreviewed_skips=[i for i,r in rows(read(full_dir/'results.json')).items() if r['outcome']=='skip' and i not in policy.get('allowed_skip_ids',[])]
    if unreviewed_skips:
        result['problems'].append('Unreviewed full-suite skips: '+str(sorted(unreviewed_skips)));result['status']='FAIL_INDEPENDENT_VERIFICATION'
    result.update(base_sha=base_sha,source_sha=head_sha,source_digest=sr['source_digest'],policy_sha256=sha(packed(policy)),
      selected_receipt_sha256=sha((selected_dir/'receipt.json').read_bytes()),full_receipt_sha256=sha((full_dir/'receipt.json').read_bytes()),
      reviewed_reference_count=len(core),retained_reviewed_count=len(core&set(head)),missing_reviewed_ids=sorted(core-set(head)),new_test_count=len(new),changed_file_test_count=len(affected))
    return result
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    for name in ['repo','baseline','candidate','policy','plan','selected','full','output']:p.add_argument('--'+name,type=pathlib.Path,required=True)
    p.add_argument('--base-sha',required=True);p.add_argument('--head-sha',required=True);p.add_argument('--fault',action='store_true');a=p.parse_args()
    result=check(a.repo,a.base_sha,a.head_sha,a.baseline,a.candidate,read(a.policy),read(a.plan),a.selected,a.full,a.fault);atomic(a.output,result)
    raise SystemExit(0 if result['status'].startswith('PASS_') else 1)
