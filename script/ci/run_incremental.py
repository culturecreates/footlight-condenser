#!/usr/bin/env python3
"""Reusable advisory pipeline. Every Rails command uses the existing DB guard."""
import argparse,fcntl,json,os,pathlib,sys
from regression_evidence import execute,read,atomic,sha,git,inventory,verify_artifacts
from incremental_select import build
from verify_incremental import check
ROOT=pathlib.Path(__file__).resolve().parents[2]

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('operation',choices=['discover','compare']);p.add_argument('--root',type=pathlib.Path,default=ROOT)
    p.add_argument('--source-sha',required=True);p.add_argument('--db',required=True);p.add_argument('--pgport',type=int,required=True)
    p.add_argument('--output',type=pathlib.Path,required=True);p.add_argument('--baseline',type=pathlib.Path);p.add_argument('--base-sha')
    p.add_argument('--candidate',type=pathlib.Path);p.add_argument('--full-db');p.add_argument('--full-fallback',action='store_true')
    p.add_argument('--require-reduced',action='store_true',help='Refuse to qualify a full fallback or full-sized selection as reduced')
    p.add_argument('--policy',type=pathlib.Path,default=ROOT/'config/ci/incremental_regression.json');p.add_argument('--fault-overlay',type=pathlib.Path)
    a=p.parse_args();root=a.root.resolve();out=a.output.resolve()
    overlay=read(a.fault_overlay) if a.fault_overlay else {}
    if overlay and os.environ.get('CONDENSER_CONTROLLED_FAULT')!='1':p.error('Controlled overlay requires explicit isolated-fault mode')
    (root/'tmp').mkdir(exist_ok=True)
    with (root/'tmp/incremental-regression.lock').open('a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        if a.operation=='discover':
            execute(root,a.source_sha,ROOT,a.db,a.pgport,out,'discovery',overlay=overlay)
            inventory(out,root,a.source_sha);return 0
        if not all((a.baseline,a.base_sha,a.candidate,a.full_db)):p.error('Compare requires baseline/candidate inventories, base SHA and separate --full-db')
        if a.db==a.full_db:p.error('Selected and full databases must differ')
        if out.exists():p.error('Use a new output attempt; completed evidence is immutable')
        policy=read(a.policy)
        try:policy_path=str(a.policy.resolve().relative_to(root))
        except ValueError:p.error('Policy must be tracked inside the candidate checkout')
        plan=build(root,a.base_sha,a.source_sha,a.baseline.resolve(),a.candidate.resolve(),policy,overlay,policy_path)
        if plan['mode']=='blocked':
            if not a.full_fallback:atomic(out/'plan.json',plan);print(json.dumps(plan['reasons']));return 3
            plan.update(mode='full',test_ids=sorted(inventory(a.candidate.resolve(),root,a.source_sha)),full_fallback_authorized=True)
        atomic(out/'plan.json',plan)
        if a.require_reduced and (plan['mode']!='incremental' or len(plan['test_ids'])>=len(inventory(a.candidate.resolve(),root,a.source_sha))):
            atomic(out/'verification.json',{'status':'BLOCKED_NO_REDUCED_SELECTION','incremental_qualified':False,'reasons':plan['reasons']});return 3
        # Always run full and verify, even when selected execution failed.
        selected_error=None
        try:execute(root,a.source_sha,ROOT,a.db,a.pgport,out/'selected','selected',plan['test_ids'],overlay)
        except Exception as error:selected_error=type(error).__name__;atomic(out/'selected-error.json',{'error_type':selected_error})
        try:execute(root,a.source_sha,ROOT,a.full_db,a.pgport,out/'full','full',overlay=overlay)
        except Exception as error:atomic(out/'full-error.json',{'error_type':type(error).__name__})
        try:report=check(root,a.base_sha,a.source_sha,a.baseline.resolve(),a.candidate.resolve(),policy,plan,out/'selected',out/'full',bool(overlay))
        except Exception as error:report={'status':'INCONCLUSIVE_INCOMPLETE_EVIDENCE','error_type':type(error).__name__,'reason':str(error)}
        atomic(out/'verification.json',report);print(json.dumps(report,indent=2));return 0 if report['status'].startswith('PASS_') else 1
if __name__=='__main__':raise SystemExit(main())
