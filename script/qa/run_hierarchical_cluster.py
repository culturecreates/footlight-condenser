#!/usr/bin/env python3
"""Run one cluster or a deduplicated union using the existing guarded runner."""
import argparse
import hashlib
import json
import os
import pathlib
import subprocess
from run_subsumption_retained_suite import PATHS,ROOT

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--model',type=pathlib.Path,required=True)
    p.add_argument('--cluster',action='append',default=[]);p.add_argument('--plan',type=pathlib.Path)
    p.add_argument('--mode',choices=['original','retained'],default='retained')
    p.add_argument('--db',required=True);p.add_argument('--pgport',required=True);p.add_argument('--output',type=pathlib.Path,required=True)
    a=p.parse_args();model=json.loads(a.model.read_text())
    if a.output.exists():p.error('Output must be a new directory')
    static={str(path.relative_to(ROOT)):hashlib.sha256(path.read_bytes()).hexdigest() for path in (ROOT/'test').rglob('*_test.rb') if 'test/system/' not in str(path.relative_to(ROOT))}
    if static!=model['static_test_files']:p.error('Test inventory is stale; run unfiltered full CI and regenerate before selecting')
    if a.plan and a.cluster:p.error('Choose clusters or a plan')
    if a.plan:
        plan=json.loads(a.plan.read_text());selected=set(plan['test_ids']);full=plan['full_pipeline']
    elif not a.cluster or 'pipeline' in a.cluster:
        selected=set(model['inventory_ids']);full=True
    else:
        available=model.get('node_test_ids',model['cluster_test_ids'])
        if any(c not in available for c in a.cluster):p.error('Unknown cluster')
        selected={test for c in a.cluster for test in available[c]};full=False
    if not selected<=set(model['inventory_ids']):p.error('Unknown test ID in plan')
    if a.mode=='retained':selected-=set(model['exclude_test_ids'])
    if not selected:p.error('Empty selected cluster')
    a.output.mkdir(parents=True,mode=0o700);out=a.output.resolve()
    (out/'selection.json').write_text(json.dumps({'test_ids':sorted(selected)}))
    env={**os.environ,'CONDENSER_CLUSTER_SELECTION':str(out/'selection.json'),'CONDENSER_AUDIT_RESULTS':str(out/'results.json')}
    cmd=['bash','script/run_local_tests.sh','--pghost','127.0.0.1','--pgport',a.pgport,'--db',a.db,'--']
    with (out/'run.log').open('w') as log:
        # Classes can be reopened in multiple files. Loading only files defining
        # selected methods can silently omit setup callbacks and mock assertions.
        # Preserve the normal definition context; filter execution, not loading.
        process=subprocess.run(cmd+PATHS+['test/contracts/hierarchical_selection.rb','test/contracts/subsumption_results.rb'],cwd=ROOT,env=env,stdout=log,stderr=subprocess.STDOUT)
    result=json.loads((out/'results.json').read_text())['tests']
    actual=[test['id'] for test in result]
    if set(actual)!=selected or len(actual)!=len(selected):raise RuntimeError('Runtime selection differs from deduplicated plan')
    expected_assertions=dict(zip(model['inventory_ids'],model.get('baseline_assertions',[])))
    losses=[{'id':test['id'],'baseline':expected_assertions[test['id']],'actual':test['assertions']} for test in result
            if test['id'] in expected_assertions and test['assertions']<expected_assertions[test['id']]]
    summary={'mode':a.mode,'clusters':a.cluster or ['pipeline'],'tests':len(result),'assertions':sum(t['assertions'] for t in result),
      'failures':sum(t['outcome']=='failure' for t in result),'errors':sum(t['outcome']=='error' for t in result),
      'skips':[t['id'] for t in result if t['outcome']=='skip'],'exit':process.returncode,'no_tests_deleted':True,
      'definition_loading':'full_normal_suite; selection filters execution only','per_test_assertion_losses':losses}
    (out/'summary.json').write_text(json.dumps(summary,indent=2)+'\n');print(json.dumps(summary))
    if losses:raise RuntimeError('Cluster lost baseline assertions; review definition context and branch execution')
    raise SystemExit(process.returncode)

if __name__=='__main__':main()
