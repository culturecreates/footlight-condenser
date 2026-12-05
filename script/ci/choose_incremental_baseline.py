#!/usr/bin/env python3
"""Resolve an explicit manual-tag baseline or the actual staging merge-base."""
import argparse,json,pathlib,re,subprocess

def git(root,*args):return subprocess.check_output(['git','-C',str(root),*args],text=True).strip()
def choose(root,tag,default):
    head=git(root,'rev-parse','HEAD')
    if not tag.startswith('refs/tags/ci/advisory-rails/') or git(root,'rev-parse',tag+'^{commit}')!=head:raise ValueError('Tag does not identify this exact candidate')
    baseline=None;basis='staging_merge_base'
    if git(root,'cat-file','-t',tag)=='tag':
        raw=git(root,'for-each-ref','--format=%(contents)',tag)
        config=json.loads(raw)
        if set(config)-{'baseline_sha','purpose'}:raise ValueError('Unknown manual trial configuration')
        baseline=config.get('baseline_sha');basis='explicit_manual_tag'
        if not isinstance(baseline,str) or not re.fullmatch('[a-f0-9]{40}',baseline):raise ValueError('Baseline must be a full commit SHA')
    if baseline is None:baseline=git(root,'merge-base',head,default)
    if subprocess.run(['git','-C',str(root),'merge-base','--is-ancestor',baseline,head]).returncode:raise ValueError('Baseline is not an ancestor')
    return {'source_sha':head,'baseline_sha':baseline,'basis':basis,'tag':tag,
            'scope':'Baseline is for authentic inventory delta, not presumed full-suite acceptance.'}
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--root',type=pathlib.Path,default=pathlib.Path('.'));p.add_argument('--tag',required=True);p.add_argument('--default',required=True);p.add_argument('--output',type=pathlib.Path,required=True);a=p.parse_args()
    if a.output.exists():p.error('Trial configuration is immutable')
    result=choose(a.root,a.tag,a.default);a.output.parent.mkdir(parents=True,exist_ok=True);a.output.write_text(json.dumps(result,indent=2)+'\n');print(result['baseline_sha'])
