#!/usr/bin/env python3
"""Explicit isolated reversible faults; commits contain specs, never faulted app bytes."""
import argparse,contextlib,fnmatch,os,pathlib,re,subprocess,sys,signal
from regression_evidence import atomic,execute,git,read,rows,sha,verify_artifacts

@contextlib.contextmanager
def mutate(root,spec):
    path=root/spec['file']
    if not spec['file'].startswith('app/') or not path.resolve().is_relative_to(root):raise ValueError('Unsafe fault target')
    original=path.read_bytes()
    if original.decode().count(spec['before'])!=1:raise ValueError('Fault anchor does not match this implementation')
    try:path.write_text(original.decode().replace(spec['before'],spec['after'],1));yield {spec['file']:sha(path.read_bytes())}
    finally:
        path.write_bytes(original)
        if path.read_bytes()!=original:raise ValueError('Source restoration failed')

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ['baseline','candidate','output']:p.add_argument('--'+name,type=pathlib.Path,required=True)
    for name in ['name','source-sha','base-sha','db','full-db']:p.add_argument('--'+name,required=True)
    p.add_argument('--pgport',required=True);a=p.parse_args();root=pathlib.Path(__file__).resolve().parents[2]
    if os.environ.get('CONDENSER_CONTROLLED_FAULT')!='1':p.error('Explicit isolated controlled-fault mode is required')
    if a.output.exists():p.error('Use a new fault attempt')
    if git(root,'diff','HEAD').strip():p.error('Inspect/restore dirty source before injecting a fault')
    def interrupted(*_):raise InterruptedError('Restoring controlled fault')
    signal.signal(signal.SIGTERM,interrupted)
    spec=read(root/'config/ci/regression_faults.json')[a.name];a.output.mkdir(parents=True)
    status={'status':'INCOMPLETE','source_sha':a.source_sha,'fault':a.name,'spec':spec}
    atomic(a.output/'fault.json',status)
    try:
        with mutate(root,spec) as overlay:
            atomic(a.output/'overlay.json',overlay)
            command=[sys.executable,str(root/'script/ci/run_incremental.py'),'compare','--source-sha',a.source_sha,
              '--base-sha',a.base_sha,'--baseline',str(a.baseline.resolve()),'--candidate',str(a.candidate.resolve()),
              '--db',a.db,'--full-db',a.full_db,'--pgport',a.pgport,'--fault-overlay',str((a.output/'overlay.json').resolve()),
              '--require-reduced','--output',str((a.output/'comparison').resolve())]
            result=subprocess.run(command,cwd=root)
            report=read(a.output/'comparison/verification.json')
            if result.returncode or report['status']!='PASS_FAULT_DETECTION' or not any(re.search(spec['expected_failure_pattern'],i) for i in report['full_failures']):raise ValueError('Expected regression detection was not independently established')
        if git(root,'diff',a.source_sha).strip():raise ValueError('Source not restored to pinned revision')
        inv=rows(read(a.candidate/'inventory.json'))
        selected={i for i,row in inv.items() if any(fnmatch.fnmatchcase(path,pattern) for path in row['definition_files'] for pattern in spec['restore_test_patterns'])}
        code=execute(root,a.source_sha,root,a.db,int(a.pgport),a.output/'restored','selected',selected)
        status.update(status='PASS_FAULT_DETECTION' if code==0 else 'FAIL_RESTORED_CONTROL',source_restored=True,
                      comparison_receipt=sha((a.output/'comparison/verification.json').read_bytes()),restored_exit=code,command=command)
        atomic(a.output/'fault.json',status);return 0 if code==0 else 1
    except BaseException as error:
        status.update(status='INCONCLUSIVE_OR_FAILED',error_type=type(error).__name__);atomic(a.output/'fault.json',status);raise
if __name__=='__main__':raise SystemExit(main())
