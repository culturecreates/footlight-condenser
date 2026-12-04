#!/usr/bin/env python3
"""Execute the proposed retained suite without deleting or modifying any test."""
import argparse
import json
import os
import pathlib
import re
import subprocess

ROOT=pathlib.Path(__file__).resolve().parents[2]
PATHS=['test/controllers','test/docs','test/helpers','test/integration','test/jobs','test/mailers',
       'test/models','test/presenters','test/queries','test/scripts','test/serializers','test/services',
       'test/shared','test/tasks','test/test_hygiene','test/foreign_key_ordered_fixtures_test.rb']

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--db',required=True);p.add_argument('--pgport',required=True)
    p.add_argument('--output',type=pathlib.Path,required=True)
    a=p.parse_args()
    proposal=json.loads((ROOT/'docs/qa/test-subsumption/retained-suite-proposal.json').read_text())
    if a.output.exists():p.error('Output must be a new directory')
    a.output.mkdir(parents=True,mode=0o700);out=a.output.resolve()
    excluded=proposal['exclude_test_ids']
    # Minitest matches both method and Class#method. Exclude method names so
    # neither representation can accidentally re-admit one of the proposals.
    names=[item.split('#',1)[1] for item in excluded]
    expression='/\\A(?!.*(?:'+'|'.join(re.escape(name) for name in names)+')).*\\z/'
    env={**os.environ,'CONDENSER_AUDIT_RESULTS':str(out/'results.json')}
    cmd=['bash','script/run_local_tests.sh','--pghost','127.0.0.1','--pgport',a.pgport,'--db',a.db,'--']
    with (out/'run.log').open('w') as log:
        result=subprocess.run(cmd+PATHS+['test/contracts/subsumption_results.rb','-n',expression],cwd=ROOT,env=env,stdout=log,stderr=subprocess.STDOUT)
    results=json.loads((out/'results.json').read_text())['tests']
    if len(results)!=proposal['proposed_retained_count']:raise RuntimeError('Observed runtime count differs from proposal')
    if {r['id'] for r in results}&set(excluded):raise RuntimeError('An excluded test was executed')
    summary={'exit':result.returncode,'tests':len(results),'assertions':sum(t['assertions'] for t in results),
      'failures':sum(t['outcome']=='failure' for t in results),'errors':sum(t['outcome']=='error' for t in results),
      'skips':[t['id'] for t in results if t['outcome']=='skip'],'excluded_ids':excluded,'no_tests_deleted':True}
    (out/'summary.json').write_text(json.dumps(summary,indent=2)+'\n');print(json.dumps(summary))
    raise SystemExit(result.returncode)
