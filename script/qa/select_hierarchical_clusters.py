#!/usr/bin/env python3
"""Advisory CI selection; unknown/shared changes fail closed to the full pipeline."""
import argparse
import json
import pathlib
import re
from build_hierarchical_clusters import owners,downstream

def select(model,changed,level='leaf'):
    all_clusters={c['id'] for c in model['clusters']};seeds=set();direct=set();reasons=[];full=level in ('full','release') or not changed
    leaf_nodes=set();all_leaf_rules=bool(changed)
    for path in changed:
        if path.startswith('/') or '..' in pathlib.PurePosixPath(path).parts:raise ValueError('Use repository-relative change paths')
        if any(re.search(pattern,path) for pattern in model['full_pipeline_patterns']):
            full=True;reasons.append(path+': shared/test infrastructure')
        observed={model['inventory_ids'][value] if isinstance(value,int) else value for value in model['observed_file_tests'].get(path,[])};component=owners(path,model)
        if not observed or not component:
            full=True;reasons.append(path+': unknown or unobserved dependency')
        seeds|=component|{cluster for cluster,tests in model['cluster_test_ids'].items() if set(tests)&observed};direct|=observed
        rules=[rule for rule in model.get('reviewed_leaf_rules',[]) if re.search(rule['pattern'],path)]
        if not rules:all_leaf_rules=False
        for rule in rules:leaf_nodes.update(rule['nodes']);reasons.append(rule['reason'])
    closure=all_clusters if full else downstream(seeds,model)
    reviewed_leaf=level=='leaf' and all_leaf_rules and not full
    if not reviewed_leaf and closure==all_clusters:full=True
    if reviewed_leaf:
        selected={test for node in leaf_nodes for test in model['node_test_ids'][node]}
        selected|={test for file,tests in model['file_test_ids'].items() if set(tests)&direct for test in tests}
        closure={cluster for cluster,tests in model['cluster_test_ids'].items() if set(tests)&selected}
    elif full or level=='parent':
        if closure==all_clusters:full=True
        selected={test for cluster in closure for test in model['cluster_test_ids'][cluster]}
    else:
        files={file for file,tests in model['file_test_ids'].items() if set(tests)&direct}
        selected={test for file in files for test in model['file_test_ids'][file]}
        selected|={test for cluster in closure-seeds for test in model['cluster_test_ids'][cluster]}
    if not selected:raise ValueError('Empty selection is never a passing CI plan')
    return {'schema_version':1,'level':level,'changed_paths':changed,'full_pipeline':full,'seed_clusters':sorted(seeds),
      'dependent_clusters':sorted(closure),'test_ids':sorted(selected),'test_count':len(selected),
      'retained_test_count':len(selected-set(model['exclude_test_ids'])),'reasons':reasons,
      'selected_nodes':sorted(leaf_nodes) if reviewed_leaf else sorted(closure),
      'dependency_basis':'reviewed leaf contracts plus every observed caller' if reviewed_leaf else 'parent dependency closure',
      'external_gates':model['external_gates'] if level=='release' or full else [],
      'status':'advisory; existing full CI remains authoritative; stale test inventory requires regeneration'}

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--model',type=pathlib.Path,required=True);p.add_argument('--changed',nargs='*',default=[])
    p.add_argument('--level',choices=['leaf','parent','full','release'],default='leaf')
    p.add_argument('--output',type=pathlib.Path,required=True);a=p.parse_args()
    if a.output.exists():p.error('Output must be new')
    a.output.write_text(json.dumps(select(json.loads(a.model.read_text()),a.changed,a.level),indent=2)+'\n')
