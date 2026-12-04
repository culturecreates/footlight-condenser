#!/usr/bin/env python3
"""Build a behavior hierarchy, explicit multi-memberships and conservative decisions.

Observed calls prove execution only. Unknown oracles/data assumptions stay null;
the builder never upgrades code overlap into a subsumption proof.
"""
import argparse
import collections
import copy
import csv
import gzip
import hashlib
import json
import pathlib
import re

ROOT=pathlib.Path(__file__).resolve().parents[2]
CONFIG=ROOT/'script/qa/hierarchical_clusters.json'

def dump(path,value):path.write_text(json.dumps(value,indent=2)+'\n')

def owners(path,config):
    return {c['id'] for c in config['clusters'] if any(re.search(p,path) for p in c['path_patterns'])}

def downstream(seeds,config):
    graph={c['id']:set(c['consumers']) for c in config['clusters']};seen=set(seeds)
    pending=list(seeds)
    while pending:
        for node in graph[pending.pop()]-seen:seen.add(node);pending.append(node)
    return seen

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--paths',type=pathlib.Path,required=True)
    p.add_argument('--details',type=pathlib.Path,required=True)
    p.add_argument('--faults',type=pathlib.Path,required=True)
    p.add_argument('--results',type=pathlib.Path,required=True)
    p.add_argument('--output',type=pathlib.Path,required=True)
    a=p.parse_args();a.output.mkdir(parents=True,exist_ok=True)
    config=json.loads(CONFIG.read_text())
    rows=list(csv.DictReader((ROOT/'docs/qa/test-subsumption/test-inventory.csv').open()))
    inventory={t['id']:t for t in rows};ids=set(inventory)
    paths=json.loads(a.paths.read_text());details=json.loads(a.details.read_text())
    outcomes={t['id']:t for t in json.loads(a.results.read_text())['tests']}
    if set(paths['tests'])!=ids or set(details)!=ids or set(outcomes)!=ids:raise ValueError('Incomplete or mismatched runtime evidence')
    if any(t['outcome'] not in ('pass','skip') for t in outcomes.values()):raise ValueError('Original runtime control failed')
    scenarios={s['id']:s for s in json.loads((ROOT/'docs/qa/test-subsumption/scenario-catalog.json').read_text())}
    decisions=json.loads((ROOT/'docs/qa/test-subsumption/subsumption-decisions.json').read_text())
    removed={d['proposed_remove'] for d in decisions}
    if not removed<=ids or len(removed)!=6:raise ValueError('Unknown consolidation proposal')
    scenario_host={s:c['id'] for c in config['clusters'] for s in c['scenarios']}
    if set(scenario_host)!=set(scenarios):raise ValueError('Scenario partition incomplete')
    faults=json.loads(a.faults.read_text())
    if not faults.get('all_sources_restored'):raise ValueError('Fault restoration unverified')
    for key in ('baseline','retained_baseline','restored_control','retained_restored_control'):
        if faults[key]['exit']:raise ValueError('Fault control did not pass')
    normalized_faults=[]
    for f in faults['faults']:
        if 'retained_result' not in f:raise ValueError('Fault comparison was not actually executed')
        normalized_faults.append({k:f[k] for k in ('id','scenario','behavior','file','detected_by','retained_detected_by','detection_lost')} | {
          'existing_original_detected_by':[test for test in f['detected_by'] if test in ids],
          'existing_retained_detected_by':[test for test in f['retained_detected_by'] if test in ids],
          'audit_probe_detected_by':[test for test in f['detected_by'] if test not in ids],
          'original_executed_ids':[t['id'] for t in f['result']['tests']],
          'retained_executed_ids':[t['id'] for t in f['retained_result']['tests']],
          'original_outcomes':dict(collections.Counter(t['outcome'] for t in f['result']['tests'])),
          'retained_outcomes':dict(collections.Counter(t['outcome'] for t in f['retained_result']['tests']))})
    if any(f['detection_lost'] for f in normalized_faults):raise ValueError('A retained set lost a demonstrated detection')
    nodes={'pipeline':{'id':'pipeline','name':'Footlight collection to publication','contract':'Reliable discovery, extraction, identity reconciliation, historical recovery and preserved publication semantics.','level':0,'children':[c['id'] for c in config['clusters']]}}
    for c in config['clusters']:
        nodes[c['id']]={**c,'level':1,'children':c['scenarios']}
    for s in scenarios.values():nodes[s['id']]={**s,'contract':s['distinct_failure_conditions'],'level':2,'parent':scenario_host[s['id']],'children':[]}
    files=collections.defaultdict(list)
    for test in rows:files[(test['scenario'],test['file'])].append(test['id'])
    for (scenario,file),members in files.items():
        key=scenario+'.'+hashlib.sha256(file.encode()).hexdigest()[:10]
        nodes[key]={'id':key,'name':file,'level':3,'parent':scenario,'contract':'Narrow source-file partition within '+scenarios[scenario]['behavior'],'case_ids':sorted(members),'children':[]}
        nodes[scenario]['children'].append(key)
    def members(node):
        if 'case_ids' not in node:node['case_ids']=sorted({test for child in node['children'] for test in members(nodes[child])})
        return node['case_ids']
    for node in nodes.values():
        cases=set(members(node));kept=cases-removed
        node.update(original_count=len(cases),retained_count=len(kept),proposed_redundant_count=len(cases&removed),
                    original_assertions=sum(outcomes[t]['assertions'] for t in cases),retained_assertions=sum(outcomes[t]['assertions'] for t in kept),
                    optimization_status='bounded_reduction_proposed' if cases&removed else 'no_safe_reduction_demonstrated')
    file_ids=collections.defaultdict(set)
    for test in rows:file_ids[test['file']].add(test['id'])
    relations=[]
    root_workflows={test for c in config['clusters'] for file in c['workflow_files'] for test in file_ids[file]}
    def calls(test_ids):return {(path,method) for test in test_ids for path,methods in paths['tests'][test].items() if not path.startswith('app/models/') for method in methods}
    for parent in list(nodes.values()):
        for child_id in parent['children']:
            child=nodes[child_id];child_cases=set(child['case_ids'])
            host=scenario_host.get(parent['id'],parent['id'])
            group=next((c for c in config['clusters'] if c['id']==host),None)
            preferred=config.get('leaf_parent_files',{}).get(child.get('name'))
            source_files=preferred or (group['workflow_files'] if group else [])
            parent_cases=({test for file in source_files for test in file_ids[file]} if source_files else root_workflows)-child_cases
            shared=calls(parent_cases)&calls(child_cases)
            status='Unverified';evidence=[]
            for f in normalized_faults:
                executed=set(f['original_executed_ids']);detected=set(f['detected_by'])
                if parent_cases and parent_cases<=executed and child_cases&detected:
                    if not parent_cases&detected:status='Independent';evidence.append(f['id']+': a child detection survives the chosen parent tests')
                    elif status!='Independent':status='Partially subsumed';evidence.append(f['id']+': parent and child detect this sampled condition; other conditions remain unproven')
            relations.append({'parent':parent['id'],'child':child_id,'classification':status,
              'parent_test_ids':sorted(parent_cases),'child_test_ids':sorted(child_cases),
              'criteria':{'executes_relevant_behavior':True if shared else None,'same_observable_outcome':False if status=='Independent' else None,
                          'same_important_failures':False if status=='Independent' else None,'same_path_and_data_assumptions':None},
              'shared_observed_non_model_call_count':len(shared),'evidence':evidence,
              'static_evidence_refs':{'artifact':'test-evidence.json.gz','lookup':'Resolve parent/child test sets through the cluster-map test index, then look up each ID in static and observed_paths.'},
              'unverified_reason':('Parent/child share executed calls, but equal assertions, relevant inputs and mocked boundaries are not fully certified.' if shared else 'No relevant shared execution is demonstrated for the selected parent tests; helper/mocking and failure evidence require review.') if status=='Unverified' else None,
              'limitation':'Calls include setup/teardown. Shared execution is not proof of an equal oracle, branch coverage or data assumptions.'})
    for decision in decisions:
        old=decision['proposed_remove'];kept=set(decision['retained_tests'])
        if not kept<=ids or kept&removed:raise ValueError('A proposed replacement is itself absent or removed')
        relations.append({'parent':'retained:'+decision['candidate_id'],'child':'case:'+old,'classification':'Subsumed',
          'parent_test_ids':sorted(kept),'child_test_ids':[old],
          'criteria':dict.fromkeys(['executes_relevant_behavior','same_observable_outcome','same_important_failures','same_path_and_data_assumptions'],True),
          'evidence':[decision['rationale'],*decision['fault_evidence']],
          'limitation':'Bounded to the reviewed current input/setup/assertion contract and exercised faults; not a global minimality claim.'})
    # Multi-memberships keep distinct evidence labels. Observed cross-component
    # execution is useful for CI dependency selection, never an assertion claim.
    memberships=[];observed_file_tests=collections.defaultdict(set)
    for test in rows:
        observed=set()
        for path in paths['tests'][test['id']]:
            observed.update(owners(path,config));observed_file_tests[path].add(test['id'])
        memberships.append({'id':test['id'],'primary_scenario':test['scenario'],'primary_cluster':scenario_host[test['scenario']],
          'related_triage_scenarios':test['related_scenarios'].split('|') if test['related_scenarios'] else [],
          'observed_components':sorted(observed),'source_file':test['file'],'source_sha256':test['source_sha256'],
          'maintenance_decision':'proposed_subsumed_copy' if test['id'] in removed else 'retain'})
    ordered_ids=sorted(ids);index={test:i for i,test in enumerate(ordered_ids)}
    output_nodes=copy.deepcopy(nodes)
    for node in output_nodes.values():node['case_indices']=[index[test] for test in node.pop('case_ids')]
    node_output={'schema_version':1,'baseline_commit':config['inventory_commit'],'root':'pipeline','test_ids':ordered_ids,'nodes':output_nodes,
      'execution_dependencies':[{'producer':c['id'],'consumer':consumer} for c in config['clusters'] for consumer in c['consumers']],
      'external_gates':config['external_gates'],'interpretation':'Primary case counts partition the suite; cross-component observed/triage memberships overlap and must not be added.'}
    dump(a.output/'cluster-map.json',node_output)
    test_sets={};compact_relations=[]
    for relation in relations:
        compact={key:value for key,value in relation.items() if key not in ('parent_test_ids','child_test_ids')}
        for role in ('parent','child'):
            members=relation[role+'_test_ids'];key=hashlib.sha256('\n'.join(members).encode()).hexdigest()[:16]
            test_sets[key]=[index[test] for test in members]
            compact[role+'_test_set']=key;compact[role+'_test_count']=len(members)
        compact_relations.append(compact)
    dump(a.output/'parent-child-matrix.json',{'test_index':'cluster-map.json:test_ids','test_sets':test_sets,'relations':compact_relations})
    with (a.output/'parent-child-matrix.csv').open('w',newline='') as stream:
        writer=csv.writer(stream,lineterminator='\n');writer.writerow(['parent','child','classification','parent_test_count','child_test_count','executes_relevant_behavior','same_observable_outcome','same_important_failures','same_path_and_data_assumptions','evidence'])
        for relation in compact_relations:writer.writerow([relation['parent'],relation['child'],relation['classification'],relation['parent_test_count'],relation['child_test_count'],*relation['criteria'].values(),' | '.join(relation['evidence'])])
    dump(a.output/'paired-fault-comparison.json',{'faults':normalized_faults,'controls':{key:{'exit':faults[key]['exit'],'tests':len(faults[key]['tests']),'assertions':sum(t['assertions'] for t in faults[key]['tests'])} for key in ('baseline','retained_baseline','restored_control','retained_restored_control')},'probe_test_ids':sorted(set(faults['baseline']['tests'][i]['id'] for i in range(len(faults['baseline']['tests'])))-ids),'detected_original_existing_suite':sum(bool(f['existing_original_detected_by']) for f in normalized_faults),'detected_retained_existing_suite':sum(bool(f['existing_retained_detected_by']) for f in normalized_faults),'detected_with_explicit_audit_probes':sum(bool(f['detected_by']) for f in normalized_faults),'lost_detections':[]})
    evidence={'static':details,'observed_paths':paths,'memberships':memberships}
    (a.output/'test-evidence.json.gz').write_bytes(gzip.compress(json.dumps(evidence,sort_keys=True,separators=(',',':')).encode(),mtime=0))
    selection={'schema_version':1,'clusters':config['clusters'],'full_pipeline_patterns':config['full_pipeline_patterns'],'external_gates':config['external_gates'],'reviewed_leaf_rules':config.get('reviewed_leaf_rules',[]),
      'inventory_ids':sorted(ids),'cluster_test_ids':{c['id']:nodes[c['id']]['case_ids'] for c in config['clusters']},
      'baseline_assertions':[outcomes[test]['assertions'] for test in sorted(ids)],
      'node_test_ids':{key:node['case_ids'] for key,node in nodes.items()},
      'file_test_ids':{file:sorted(cases) for file,cases in file_ids.items()},'test_source_sha256':{test['file']:test['source_sha256'] for test in rows},
      'static_test_files':{str(path.relative_to(ROOT)):hashlib.sha256(path.read_bytes()).hexdigest() for path in (ROOT/'test').rglob('*_test.rb') if 'test/system/' not in str(path.relative_to(ROOT))},
      'observed_file_tests':{file:sorted(index[test] for test in cases) for file,cases in observed_file_tests.items()},'exclude_test_ids':sorted(removed)}
    dump(a.output/'ci-selection-model.json',selection)
    summary={'original_tests':len(ids),'proposed_retained_tests':len(ids-removed),'proposed_removed_cases':len(removed),
      'original_assertions':sum(t['assertions'] for t in outcomes.values()),'retained_assertions':sum(t['assertions'] for key,t in outcomes.items() if key not in removed),
      'method_source_lines_proposed_for_removal':sum(int(inventory[t]['body_end_line'])-int(inventory[t]['line'])+1 for t in removed),
      'clusters':[{k:nodes[c['id']][k] for k in ('id','name','original_count','retained_count','original_assertions','retained_assertions','optimization_status')} for c in config['clusters']],
      'relation_counts':dict(collections.Counter(r['classification'] for r in relations)),
      'success_criterion':'partially_demonstrated; clusters without a justified reduction remain explicitly unresolved',
      'limitations':['Not all 3452 assertion/helper/data contracts have been manually certified.','TracePoint observes main-thread Ruby calls including setup and teardown, not branch or assertion coverage.','The two new ownership probes are opt-in audit evidence, not retroactive protection of the original suite.','No original test or application source is removed. Cleanup changes require review.']}
    dump(a.output/'summary.json',summary);print(json.dumps(summary))

if __name__=='__main__':main()
