#!/usr/bin/env python3
"""Controlled source faults in a disposable worktree, always restored in finally.

Every Rails invocation uses run_local_tests.sh; no fixture data, network or
application database is used. A nonzero exit without a completed test reporter
is invalid evidence, not a killed mutation.
"""
import argparse
import fcntl
import hashlib
import json
import os
import pathlib
import signal
import subprocess
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]

def sha(data): return hashlib.sha256(data).hexdigest()

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--db',required=True)
    parser.add_argument('--pgport',required=True)
    parser.add_argument('--output',type=pathlib.Path,required=True)
    parser.add_argument('--config',type=pathlib.Path,default=ROOT/'script/qa/subsumption_faults.json')
    args=parser.parse_args()
    if os.environ.get('CONDENSER_AUDIT_FAULTS')!='1': parser.error('Set CONDENSER_AUDIT_FAULTS=1 in a disposable worktree')
    (ROOT/'tmp').mkdir(exist_ok=True)
    lock=(ROOT/'tmp/subsumption-faults.lock').open('a')
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    def interrupted(_signal,_frame): raise InterruptedError('Fault experiment interrupted; restoring source')
    signal.signal(signal.SIGTERM,interrupted)
    config=json.loads(args.config.read_text())
    faults=config['faults']
    if args.output.exists(): parser.error('Output must be a new directory')
    for fault in faults:
        path=ROOT/fault['file']
        if not fault['file'].startswith('app/') or not path.resolve().is_relative_to(ROOT): parser.error('Unsafe source target')
        dirty=subprocess.run(['git','diff','HEAD','--',fault['file']],cwd=ROOT,capture_output=True,text=True,check=True).stdout
        if dirty: parser.error('Source target has uncommitted changes: '+fault['file'])
        expected=subprocess.run(['git','show',config['baseline_commit']+':'+fault['file']],cwd=ROOT,capture_output=True,check=True).stdout
        if expected!=path.read_bytes(): parser.error('Source differs from pinned audit baseline: '+fault['file'])
        if path.read_text().count(fault['before'])!=1: parser.error('Mutation anchor must occur exactly once: '+fault['id'])
    args.output.mkdir(parents=True,mode=0o700)
    output=args.output.resolve()
    runner=['bash','script/run_local_tests.sh','--pghost','127.0.0.1','--pgport',args.pgport,'--db',args.db,'--']
    reporter='test/contracts/subsumption_results.rb'
    tests=sorted({path for fault in faults for path in fault['tests']})
    def run(name,paths):
        result_path=output/(name+'.json')
        env={**os.environ,'CONDENSER_AUDIT_RESULTS':str(result_path)}
        start=time.monotonic()
        with (output/(name+'.log')).open('w') as log:
            proc=subprocess.run(runner+paths+[reporter],cwd=ROOT,env=env,stdout=log,stderr=subprocess.STDOUT,timeout=240)
        if not result_path.exists(): raise RuntimeError(name+': no completed test evidence; inspect log')
        result=json.loads(result_path.read_text())
        if not result.get('tests'): raise RuntimeError(name+': no tests executed')
        return {'exit':proc.returncode,'seconds':round(time.monotonic()-start,3),**result}
    baseline=run('baseline',tests)
    if baseline['exit'] or any(t['outcome'] not in ('pass','skip') for t in baseline['tests']): raise RuntimeError('Baseline must pass before fault injection')
    baselines={t['id'] for t in baseline['tests'] if t['outcome']=='pass'}
    report={'schema_version':1,'baseline_commit':config['baseline_commit'],'baseline':baseline,'faults':[]}
    for fault in faults:
        path=ROOT/fault['file']; original=path.read_bytes()
        try:
            path.write_text(original.decode().replace(fault['before'],fault['after'],1))
            result=run(fault['id'],fault['tests'])
            if any(t['id'] not in baselines for t in result['tests']): raise RuntimeError('Mutant executed a non-baselined test')
            detected=[t for t in result['tests'] if t['outcome'] in ('failure','error')]
            if result['exit'] and not detected: raise RuntimeError('Nonzero exit without a test detection')
            report['faults'].append({**fault,'source_sha256':sha(original),'detected_by':[t['id'] for t in detected],'result':result,'verdict':'detected' if detected else 'survived'})
        finally:
            path.write_bytes(original)
            if sha(path.read_bytes())!=sha(original): raise RuntimeError('Source restoration failed')
            (output/'report.json').write_text(json.dumps(report,indent=2)+'\n')
        print(fault['id']+': '+report['faults'][-1]['verdict'],flush=True)
    report['restored_control']=run('restored-control',tests)
    if report['restored_control']['exit']: raise RuntimeError('Restored control failed')
    report['all_sources_restored']=True
    (output/'report.json').write_text(json.dumps(report,indent=2)+'\n')
    print('Restored control passed',flush=True)

if __name__=='__main__': main()
