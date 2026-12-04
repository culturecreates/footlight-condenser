#!/usr/bin/env python3
"""Summarize actual per-test fault observations, without claiming global sufficiency."""
import argparse
import collections
import json
import pathlib

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--report',type=pathlib.Path,action='append',required=True)
    p.add_argument('--proposal',type=pathlib.Path,required=True)
    p.add_argument('--output',type=pathlib.Path,required=True)
    a=p.parse_args(); proposal=json.loads(a.proposal.read_text()); excluded=set(proposal['exclude_test_ids'])
    rows=[]; controls=[]; all_baseline=set()
    for path in a.report:
        report=json.loads(path.read_text())
        if not report.get('all_sources_restored'):raise ValueError('Source restoration was not verified')
        for key in ('baseline','restored_control'):
            result=report[key]
            if result['exit'] or any(t['outcome'] not in ('pass','skip') for t in result['tests']):raise ValueError('Control failed')
            controls.append({'group':path.parent.name,'phase':key,'tests':len(result['tests']),'assertions':sum(t['assertions'] for t in result['tests']),'skips':sum(t['outcome']=='skip' for t in result['tests']),'exit':result['exit']})
            all_baseline.update(t['id'] for t in result['tests'])
        for f in report['faults']:
            detected=set(f['detected_by']); retained=detected-excluded
            if detected and not retained:raise ValueError('Proposed retirement loses a detected fault: '+f['id'])
            suites=collections.defaultdict(lambda:collections.Counter())
            for test in f['result']['tests']:suites[test['id'].split('#')[0]][test['outcome']]+=1
            rows.append({k:f[k] for k in ('id','scenario','behavior','file','source_sha256')} | {
                'verdict':f['verdict'],'observed_test_count':len(f['result']['tests']),
                'assertion_failures':sum(t['outcome']=='failure' for t in f['result']['tests']),
                'behavior_errors':sum(t['outcome']=='error' for t in f['result']['tests']),
                'suite_outcomes':dict(suites),'detected_by':sorted(detected),
                'detected_by_proposed_retained_tests':sorted(retained)})
    killed=[r['id'] for r in rows if r['verdict']=='detected']
    masks=collections.defaultdict(int)
    for index,fault in enumerate(killed):
        for row in rows:
            if row['id']==fault:
                for test in row['detected_by_proposed_retained_tests']:masks[test]|=1<<index
    # Exact set cover for this small finite kill matrix, not for the application's
    # behavior or its unknown faults. Its deliberately small answer is a witness
    # showing why mutation score alone cannot define a retained production suite.
    dp={0:()}
    for test,mask in sorted(masks.items()):
        for previous,chosen in list(dp.items()):
            union=previous|mask; candidate=chosen+(test,)
            if union not in dp or (len(candidate),candidate)<(len(dp[union]),dp[union]):dp[union]=candidate
    cover=dp.get((1<<len(killed))-1,())
    result={'schema_version':1,'baseline_commit':proposal['baseline_commit'],'fault_count':len(rows),
      'detected_faults':len(killed),'surviving_faults':[r['id'] for r in rows if r['verdict']=='survived'],
      'unique_baselined_test_ids':len(all_baseline),'control_runs':controls,'faults':rows,
      'proposed_retirement_preserves_all_observed_detections':True,
      'mathematical_minimum_for_detected_fault_sample_only':{'test_count':len(cover),'test_ids':cover,
        'not_a_recommended_production_suite':True,'reason':'The controlled sample omits many critical behaviors and has a survivor.'},
      'limitations':['These are targeted behavioral faults, not exhaustive mutation analysis.','Fault detections were observed in focused groups including the proposed removals; retained detections are the remaining recorded test failures, not an independently rerun filtered mutant suite.','A restored passing control follows each experiment group. Boot failures or absent reporter output are invalid evidence, never killed mutants.']}
    a.output.write_text(json.dumps(result,indent=2)+'\n')
    print(json.dumps({k:result[k] for k in ('fault_count','detected_faults','surviving_faults','unique_baselined_test_ids')}))

if __name__=='__main__':main()
