import copy
import json
import pathlib
import subprocess
import sys
import tempfile
import unittest
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[2]/'script/qa'))
import shadow_checkpoint as s

class ShadowCheckpointTest(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup);self.root=pathlib.Path(self.temp.name)
        for d in ['app','test','script','script/qa','test/contracts']:(self.root/d).mkdir(parents=True,exist_ok=True)
        (self.root/'app/a.rb').write_text('guard = true\n')
        (self.root/'test/a_test.rb').write_text('test definition\n')
        # A real subprocess fixture exercises reporter/exit/discovery boundaries,
        # not Rails or the production fetcher. It has no DB/network access.
        (self.root/'script/run_local_tests.sh').write_text('''#!/bin/bash
python3 - <<'FAKE'
import json,os,pathlib
out=pathlib.Path(os.environ['CONDENSER_AUDIT_RESULTS'])
ids=json.loads(pathlib.Path(os.environ['CONDENSER_CLUSTER_SELECTION']).read_text())['test_ids'] if 'CONDENSER_CLUSTER_SELECTION' in os.environ else ['A#a']
tests=[{'id':i,'assertions':3,'seconds':0.001,'outcome':'pass','failure_classes':[]} for i in ids]
out.write_text(json.dumps({'tests':tests}))
if 'CONDENSER_TEST_INVENTORY' in os.environ:pathlib.Path(os.environ['CONDENSER_TEST_INVENTORY']).write_text(json.dumps({'tests':[{'id':i} for i in ids]}))
pathlib.Path(os.environ['CONDENSER_SHADOW_TIMING']).write_text(json.dumps({'tests':{i:{'setup_seconds':0.0001} for i in ids}}))
FAKE
''')
        self.git('init','-q');self.git('add','.');self.git('-c','user.name=Test','-c','user.email=test@example.invalid','commit','-qm','fixture')
        self.source=self.git('rev-parse','HEAD').decode().strip()
    def git(self,*args):return subprocess.check_output(['git',*args],cwd=self.root,stderr=subprocess.DEVNULL)
    def runset(self,ids=('A#a',),failure=False):
        return ({'source_commit':'one','source_fingerprint':'bytes','configuration_fingerprint':'config'},
                [{'id':i,'outcome':'failure' if failure else 'pass','assertions':3} for i in ids])
    def experiment(self):
        e=s.Experiment.__new__(s.Experiment);e.root=self.root;e.source=self.source;e.db='footlight_condenser_mock_test';e.port=55444
        e.output=self.root/'output';e.output.mkdir();e.config={'seed':20261204};e.config_id='configuration';e.original=s.clean_source(self.root,self.source)
        return e
    def test_equal_comparison(self):self.assertTrue(s.compare(self.runset(),self.runset())['detection_preserved'])
    def test_missing_fault_fails(self):
        result=s.compare(self.runset(),self.runset(('A#a','B#b'),True));self.assertEqual(['A#a','B#b'],result['missed_failure_ids']);self.assertFalse(result['detection_preserved'])
    def test_different_commit_rejected(self):
        a=self.runset();b=self.runset();b[0]['source_commit']='other'
        with self.assertRaises(ValueError):s.compare(a,b)
    def test_different_working_bytes_rejected(self):
        a=self.runset();b=self.runset();b[0]['source_fingerprint']='other'
        with self.assertRaises(ValueError):s.compare(a,b)
    def test_different_configuration_rejected(self):
        a=self.runset();b=self.runset();b[0]['configuration_fingerprint']='other'
        with self.assertRaises(ValueError):s.compare(a,b)
    def test_assertion_loss_fails(self):
        a=self.runset();a[1][0]['assertions']=2;self.assertFalse(s.compare(a,self.runset())['detection_preserved'])
    def test_skip_disagreement_fails(self):
        a=self.runset();a[1][0]['outcome']='skip';self.assertFalse(s.compare(a,self.runset())['detection_preserved'])
    def test_extra_selected_id_fails(self):self.assertFalse(s.compare(self.runset(('Unknown#x',)),self.runset())['detection_preserved'])
    def test_working_edit_rejected(self):
        (self.root/'app/a.rb').write_text('changed')
        with self.assertRaises(ValueError):s.clean_source(self.root,self.source)
    def test_untracked_test_rejected(self):
        (self.root/'test/new_test.rb').write_text('new')
        with self.assertRaises(ValueError):s.clean_source(self.root,self.source)
    def test_fixture_edit_changes_fingerprint(self):
        before=s.source_state(self.root,self.source)['fingerprint'];(self.root/'test/a_test.rb').write_text('other')
        self.assertNotEqual(before,s.source_state(self.root,self.source)['fingerprint'])
    def test_docs_checkpoint_preserves_source_fingerprint(self):
        before=s.clean_source(self.root,self.source)['fingerprint'];(self.root/'README.md').write_text('new record')
        self.git('add','README.md');self.git('-c','user.name=Test','-c','user.email=test@example.invalid','commit','-qm','docs')
        self.assertEqual(before,s.clean_source(self.root,self.source)['fingerprint'])
    def test_mutation_restored_after_exception(self):
        with self.assertRaises(RuntimeError):
            with s.mutation(self.root,{'file':'app/a.rb','before':'true','after':'false'}):raise RuntimeError('interruption')
        self.assertEqual('guard = true\n',(self.root/'app/a.rb').read_text())
    def test_nonunique_anchor_rejected(self):
        with self.assertRaises(ValueError):
            with s.mutation(self.root,{'file':'app/a.rb','before':'absent','after':'false'}):pass
    def test_stale_test_definitions_force_unfiltered_discovery(self):
        model={'static_test_files':s.static_tests(self.root)}
        original=s.select
        try:
            s.select=lambda *args:{'full_pipeline':False,'test_ids':['old'],'reasons':[]}
            (self.root/'test/a_test.rb').write_text('new definition')
            plan=s.plan_for(model,self.root,['test/a_test.rb']);self.assertTrue(plan['full_pipeline']);self.assertEqual([],plan['test_ids'])
        finally:s.select=original
    def test_complete_step_reused_without_second_execution(self):
        e=self.experiment();first=e.run('full');self.assertEqual(first,e.run('full'))
        self.assertEqual('completed',s.load(e.output/'full/step.json')['status'])
    def test_source_change_cannot_reuse_completed_step(self):
        e=self.experiment();e.run('full');(self.root/'app/a.rb').write_text('different')
        with self.assertRaises(ValueError):e.run('full')
    def test_configuration_change_cannot_reuse_step(self):
        e=self.experiment();e.run('full');e.config_id='different'
        with self.assertRaises(ValueError):e.run('full')
    def test_tampered_artifact_rejected(self):
        e=self.experiment();e.run('full');(e.output/'full/results.json').write_text('{}')
        with self.assertRaises(ValueError):e.run('full')
    def test_running_step_quarantined_and_rerun(self):
        e=self.experiment();(e.output/'full').mkdir();s.atomic_json(e.output/'full/step.json',{'status':'running'})
        result=e.run('full');self.assertEqual(1,result[0]['tests']);self.assertTrue((e.output/'full.interrupted-1/step.json').exists())
    def test_duplicate_report_ids_rejected(self):
        p=self.root/'bad.json';s.atomic_json(p,{'tests':[{'id':'a'},{'id':'a'}]})
        with self.assertRaises(ValueError):s.read_results(p)
    def test_missing_report_is_interrupted_not_detection(self):
        # A wrapper that exits before reporter completion must not kill a fault.
        (self.root/'script/run_local_tests.sh').write_text('exit 2\n')
        self.git('add','.');self.git('-c','user.name=Test','-c','user.email=test@example.invalid','commit','-qm','broken wrapper')
        self.source=self.git('rev-parse','HEAD').decode().strip();e=self.experiment()
        with self.assertRaises(FileNotFoundError):e.run('full')
        self.assertEqual('interrupted',s.load(e.output/'full/step.json')['status'])
if __name__=='__main__':unittest.main()
