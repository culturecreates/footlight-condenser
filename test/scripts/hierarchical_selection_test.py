import json
import pathlib
import sys
import unittest

ROOT=pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'script/qa'))
from select_hierarchical_clusters import select

class HierarchicalSelectionTest(unittest.TestCase):
    def setUp(self):
        self.model=json.loads((ROOT/'script/qa/hierarchical_clusters.json').read_text())
        self.model['cluster_test_ids']={c['id']:[c['id']+'Case#test_contract'] for c in self.model['clusters']}
        self.model['inventory_ids']=[t for tests in self.model['cluster_test_ids'].values() for t in tests]
        self.model['node_test_ids']={scenario:self.model['cluster_test_ids'][c['id']] for c in self.model['clusters'] for scenario in c['scenarios']}
        self.model['file_test_ids']={c['id']+'_test.rb':self.model['cluster_test_ids'][c['id']] for c in self.model['clusters']}
        self.model['exclude_test_ids']=[]
        self.model['observed_file_tests']={
          'app/services/health/configuration_readiness.rb':['OCase#test_contract'],
          'app/services/distillator/fetch_cache_store.rb':['TCase#test_contract'],
          'app/services/resource_lists/discovery_values.rb':['DCase#test_contract']}

    def test_shared_transport_change_selects_every_transitive_consumer(self):
        result=select(self.model,['app/services/distillator/fetch_cache_store.rb'])
        self.assertEqual(set('TDEIHPOQ'),set(result['dependent_clusters']))
        self.assertEqual(8,result['test_count'])

    def test_health_leaf_does_not_invent_a_transport_dependency(self):
        result=select(self.model,['app/services/health/configuration_readiness.rb'])
        self.assertEqual(['O','Q'],result['dependent_clusters'])
        self.assertEqual(2,result['test_count'])

    def test_observed_cross_cluster_consumer_is_never_dropped_in_parent_mode(self):
        path='app/services/health/configuration_readiness.rb'
        self.model['observed_file_tests'][path].append('TCase#test_contract')
        result=select(self.model,[path],'parent')
        self.assertEqual(8,result['test_count'])
        self.assertTrue(result['full_pipeline'])

    def test_discovery_change_follows_downstream_not_upstream(self):
        result=select(self.model,['app/services/resource_lists/discovery_values.rb'],'parent')
        self.assertEqual(set('DEIHPOQ'),set(result['dependent_clusters']))
        self.assertNotIn('TCase#test_contract',result['test_ids'])

    def test_dsl_shared_state_forces_full_pipeline(self):
        self.assertTrue(select(self.model,['app/services/dsl/core/algorithm_runner.rb'])['full_pipeline'])

    def test_unknown_source_does_not_silently_select_nothing(self):
        result=select(self.model,['app/services/new_subsystem.rb'])
        self.assertTrue(result['full_pipeline']);self.assertEqual(8,result['test_count'])

    def test_new_unobserved_file_in_known_component_still_runs_full(self):
        self.assertTrue(select(self.model,['app/services/health/new_diagnostic.rb'])['full_pipeline'])

    def test_changed_or_new_test_may_not_be_omitted_by_a_stale_manifest(self):
        self.assertTrue(select(self.model,['test/services/new_test.rb'])['full_pipeline'])

    def test_no_changes_defaults_to_full(self):
        self.assertTrue(select(self.model,[])['full_pipeline'])

    def test_repeated_cross_cluster_memberships_execute_once(self):
        path='app/services/health/configuration_readiness.rb'
        result=select(self.model,[path,path])
        self.assertEqual(len(result['test_ids']),len(set(result['test_ids'])))

    def test_release_plan_retains_external_evidence_obligations(self):
        result=select(self.model,[],'release')
        self.assertTrue(result['full_pipeline']);self.assertTrue(result['external_gates'])

    def test_absolute_or_parent_paths_are_refused(self):
        for path in ('/app/a.rb','../app/a.rb'):
            with self.assertRaises(ValueError):select(self.model,[path])

if __name__=='__main__':unittest.main()
