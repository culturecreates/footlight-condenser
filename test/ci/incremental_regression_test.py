import copy,json,os,pathlib,subprocess,sys,tempfile,unittest
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[2]/'script/ci'))
import incremental_select as planner
import verify_incremental as oracle
import regression_evidence as evidence

POLICY={'reviewed_test_patterns':['test/core_test.rb'],'owned_source_patterns':['app/owned.rb'],
        'documentation_patterns':['docs/*','README.md'],'allowed_skip_ids':[]}
def item(identity,file,contexts=None):return {'id':identity,'file':file,'definition_files':contexts or [file]}
def result(identity,outcome='pass',assertions=2):return {'id':identity,'outcome':outcome,'assertions':assertions,'failure_classes':[],'skip_classes':[],'skip_reason_sha256':None}
class SelectionTest(unittest.TestCase):
    def setUp(self):
        self.base={'Core#test_one':item('Core#test_one','test/core_test.rb'),
          'Changed#test_old':item('Changed#test_old','test/changed_test.rb'),
          'Other#test_keep':item('Other#test_keep','test/other_test.rb')}
        self.head=copy.deepcopy(self.base);self.head['Changed#test_new']=item('Changed#test_new','test/changed_test.rb')
        self.changed={'app/owned.rb':'M','test/changed_test.rb':'M'}
    def plan(self,head=None,changes=None):return planner.construct(POLICY,self.base,head or self.head,self.changed if changes is None else changes,{'app/owned.rb'})
    def validate(self,plan=None,selected=None,full=None,selected_exit=0,full_exit=0,fault=False,allowed_skip_ids=None):
        plan=plan or self.plan();expected,unsafe,*_=oracle.independently_expected(POLICY,self.base,self.head,self.changed,{'app/owned.rb'})
        selected=selected if selected is not None else {i:result(i) for i in plan['test_ids']}
        full=full if full is not None else {i:result(i) for i in self.head}
        return oracle.validate(plan,expected,unsafe,self.base,self.head,selected,full,selected_exit,full_exit,fault,allowed_skip_ids)
    def test_new_method_and_every_old_method_in_modified_file(self):
        p=self.plan();self.assertEqual({'Core#test_one','Changed#test_old','Changed#test_new'},set(p['test_ids']))
    def test_core_is_never_dropped_for_unrelated_test_change(self):self.assertIn('Core#test_one',self.plan()['test_ids'])
    def test_new_runtime_id_outside_changed_file_still_included(self):
        h={**self.head,'Other#test_new':item('Other#test_new','test/other_test.rb')};self.assertIn('Other#test_new',self.plan(h)['test_ids'])
    def test_reopened_class_setup_selects_methods_defined_elsewhere(self):
        h=copy.deepcopy(self.head);h['Other#test_keep']['definition_files'].append('test/changed_test.rb')
        self.assertIn('Other#test_keep',self.plan(h)['test_ids'])
    def test_removed_runtime_id_blocks(self):
        h={i:r for i,r in self.head.items() if i!='Core#test_one'};p=self.plan(h);self.assertEqual('blocked',p['mode']);self.assertIn('Core#test_one',p['removed_test_ids'])
    def test_renamed_method_blocks_instead_of_retiring_reference(self):
        h=copy.deepcopy(self.head);h['Core#renamed']=h.pop('Core#test_one');self.assertEqual('blocked',self.plan(h)['mode'])
    def test_removed_test_file_blocks_even_if_ids_survive(self):self.assertEqual('blocked',self.plan(changes={'test/changed_test.rb':'D'})['mode'])
    def test_unknown_source_blocks(self):self.assertEqual('blocked',self.plan(changes={'app/unreviewed.rb':'M'})['mode'])
    def test_new_source_blocks_even_if_pattern_has_owner(self):self.assertEqual('blocked',self.plan(changes={'app/owned.rb':'A'})['mode'])
    def test_shared_fixture_blocks(self):self.assertEqual('blocked',self.plan(changes={'test/fixtures/events.yml':'M'})['mode'])
    def test_shared_test_helper_blocks(self):self.assertEqual('blocked',self.plan(changes={'test/test_helper.rb':'M'})['mode'])
    def test_changed_file_with_no_runtime_context_blocks(self):self.assertEqual('blocked',self.plan(changes={'test/orphan_test.rb':'M'})['mode'])
    def test_documentation_keeps_reviewed_core(self):
        p=self.plan(head=self.base,changes={'docs/notes.md':'M'});self.assertEqual('incremental',p['mode']);self.assertEqual(['Core#test_one'],p['test_ids'])
    def test_matching_selected_full_pass(self):self.assertEqual('PASS_ADVISORY_COMPARISON',self.validate()['status'])
    def test_wrong_planner_union_rejected_independently(self):
        p=self.plan();p['test_ids'].remove('Changed#test_old');self.assertEqual('FAIL_INDEPENDENT_VERIFICATION',self.validate(p)['status'])
    def test_missing_executed_id_rejected(self):
        selected={i:result(i) for i in self.plan()['test_ids'] if i!='Changed#test_new'};self.assertIn('Actual selected runtime IDs differ',self.validate(selected=selected)['problems'])
    def test_incomplete_full_results_rejected(self):
        full={i:result(i) for i in self.plan()['test_ids']};self.assertIn('Full runtime IDs differ from candidate discovery',self.validate(full=full)['problems'])
    def test_full_only_failure_fails_even_if_selected_green(self):
        full={i:result(i) for i in self.head};full['Other#test_keep']=result('Other#test_keep','failure');d=self.validate(full=full,full_exit=1)
        self.assertEqual(['Other#test_keep'],d['missed_failures']);self.assertEqual('FAIL_INDEPENDENT_VERIFICATION',d['status'])
    def test_changed_assertion_count_rejected(self):
        selected={i:result(i) for i in self.plan()['test_ids']};selected['Core#test_one']['assertions']=1;self.assertTrue(self.validate(selected=selected)['common_differences'])
    def test_skip_classification_rejected(self):
        selected={i:result(i) for i in self.plan()['test_ids']};selected['Core#test_one']['outcome']='skip';selected['Core#test_one']['skip_classes']=['Skip']
        self.assertTrue(self.validate(selected=selected)['common_differences'])
    def test_matching_unreviewed_skip_never_leaves_qualification_true(self):
        selected={i:result(i) for i in self.plan()['test_ids']};full={i:result(i) for i in self.head}
        selected['Core#test_one']=full['Core#test_one']=result('Core#test_one','skip',0)
        denied=self.validate(selected=selected,full=full,allowed_skip_ids=[])
        self.assertEqual('FAIL_INDEPENDENT_VERIFICATION',denied['status']);self.assertFalse(denied['incremental_qualified'])
        allowed=self.validate(selected=selected,full=full,allowed_skip_ids=['Core#test_one'])
        self.assertEqual('PASS_ADVISORY_COMPARISON',allowed['status']);self.assertTrue(allowed['incremental_qualified'])
    def test_nonzero_exit_without_failure_rejected(self):self.assertIn('selected exit/outcome inconsistency',self.validate(selected_exit=1)['problems'])
    def test_matching_failures_do_not_accept_control_source(self):
        selected={i:result(i) for i in self.plan()['test_ids']};full={i:result(i) for i in self.head};selected['Core#test_one']=full['Core#test_one']=result('Core#test_one','failure')
        self.assertEqual('FAIL_INDEPENDENT_VERIFICATION',self.validate(selected=selected,full=full,selected_exit=1,full_exit=1)['status'])
    def test_controlled_fault_requires_full_detection_and_same_outcomes(self):
        selected={i:result(i) for i in self.plan()['test_ids']};full={i:result(i) for i in self.head};selected['Core#test_one']=full['Core#test_one']=result('Core#test_one','failure')
        self.assertEqual('PASS_FAULT_DETECTION',self.validate(selected=selected,full=full,selected_exit=1,full_exit=1,fault=True)['status'])
    def test_fault_surviving_full_fails(self):self.assertIn('Fault survived authoritative full execution',self.validate(fault=True)['problems'])
    def test_full_fallback_does_not_qualify_retirement_or_narrow_selection(self):
        head={i:r for i,r in self.head.items() if i!='Core#test_one'}
        p=planner.construct(POLICY,self.base,head,self.changed,{'app/owned.rb'})
        expected,unsafe,*_=oracle.independently_expected(POLICY,self.base,head,self.changed,{'app/owned.rb'})
        p.update(mode='full',test_ids=sorted(head),full_fallback_authorized=True)
        data={i:result(i) for i in head};d=oracle.validate(p,expected,unsafe,self.base,head,data,data,0,0)
        self.assertEqual('PASS_FULL_FALLBACK_ONLY',d['status']);self.assertTrue(d['retirement_review_required']);self.assertFalse(d['incremental_qualified'])
    def test_duplicate_planned_id_rejected(self):
        p=self.plan();p['test_ids'].append(p['test_ids'][0]);self.assertIn('Duplicate planned IDs',self.validate(p)['problems'])
    def test_invalid_report_identifiers_rejected(self):
        with self.assertRaises(ValueError):evidence.rows({'tests':[result('A#a'),result('A#a')]})
    def test_empty_results_rejected(self):
        with self.assertRaises(ValueError):evidence.rows({'tests':[]})

class LocalTransportTest(unittest.TestCase):
    def test_socket_and_explicit_loopback_use_existing_guarded_transports(self):
        self.assertEqual('/var/run/postgresql',evidence.local_host({'PGHOST':'/var/run/postgresql'}))
        self.assertEqual('127.0.0.1',evidence.local_host({}))
        self.assertEqual('127.0.0.1',evidence.local_host({'PGHOST':'127.0.0.1'}))
    def test_remote_routing_is_rejected_before_environment_queries(self):
        for env in ({'PGHOST':'db.example.invalid'},{'PGHOST':'localhost'},{'PGHOSTADDR':'192.0.2.5'},
                    {'DATABASE_URL':'postgres://example.invalid/db'},{'TEST_DATABASE_URL':'postgres://example.invalid/db'}):
            with self.subTest(env=env),self.assertRaises(ValueError):evidence.local_host(env)

class RuntimeContractTest(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup);self.root=pathlib.Path(self.temp.name)
        (self.root/'test').mkdir();(self.root/'test/a_test.rb').write_text('class ActualRuntimeTest < Minitest::Test\n def test_existing; assert true; end\nend\n')
        (self.root/'test/b_test.rb').write_text('class ActualRuntimeTest\n def setup; assert true; end\nend\n')
        (self.root/'driver.rb').write_text('require "minitest/autorun"\nDir[File.join(ENV.fetch("REGRESSION_ROOT"),"test/*_test.rb")].sort.each { |file| require file }\n')
    def run_ruby(self,selection=None,discover=False):
        out=self.root/('out'+str(len(list(self.root.glob('out*')))));out.mkdir();env=os.environ.copy();env.pop('RUBYOPT',None)
        env.update(REGRESSION_ROOT=str(self.root),REGRESSION_RESULTS=str(out/'results.json'))
        if discover:env['REGRESSION_INVENTORY']=str(out/'inventory.json')
        if selection is not None:
            evidence.atomic(out/'selection.json',{'test_ids':selection});env['REGRESSION_SELECTION']=str(out/'selection.json')
        contract=pathlib.Path(__file__).resolve().parents[2]/'script/ci/regression_contract.rb'
        args=['ruby','-r',str(contract),str(self.root/'driver.rb')]
        if discover:args+=['-n','/\\A__no_matching_test__\\z/']
        proc=subprocess.run(args,env=env,capture_output=True,text=True)
        self.assertTrue((out/'results.json').exists(),proc.stdout+proc.stderr);return proc,out
    def test_authentic_runtime_discovery_retains_reopened_class_context(self):
        proc,out=self.run_ruby(discover=True);self.assertIn(proc.returncode,(0,1));self.assertEqual([],evidence.read(out/'results.json')['tests'])
        row=evidence.read(out/'inventory.json')['tests'][0];self.assertEqual('ActualRuntimeTest#test_existing',row['id']);self.assertEqual(['test/a_test.rb','test/b_test.rb'],row['definition_files'])
    def test_filtered_execution_preserves_setup_assertions(self):
        proc,out=self.run_ruby(['ActualRuntimeTest#test_existing']);self.assertEqual(0,proc.returncode);row=evidence.read(out/'results.json')['tests'][0];self.assertEqual(2,row['assertions'])
    def test_new_method_in_existing_file_is_discovered_and_executes(self):
        with (self.root/'test/a_test.rb').open('a') as f:f.write('class ActualRuntimeTest\n def test_new_method; assert_equal 2, 1+1; end\nend\n')
        proc,out=self.run_ruby(discover=True);ids={r['id'] for r in evidence.read(out/'inventory.json')['tests']};self.assertEqual(2,len(ids));self.assertIn('ActualRuntimeTest#test_new_method',ids)
        proc,out=self.run_ruby(sorted(ids));self.assertEqual(0,proc.returncode);self.assertEqual(4,sum(r['assertions'] for r in evidence.read(out/'results.json')['tests']))
    def test_child_ruby_process_cannot_replace_parent_report(self):
        contract=pathlib.Path(__file__).resolve().parents[2]/'script/ci/regression_contract.rb'
        code='require "minitest/autorun"; class ChildOnlyTest < Minitest::Test; def test_child; assert true; end; end'
        with (self.root/'test/a_test.rb').open('a') as f:
            f.write('class ActualRuntimeTest\n def test_spawn_child; assert system(RbConfig.ruby, "-r", '+json.dumps(str(contract))+', "-e", '+json.dumps(code)+'); end\nend\n')
        proc,out=self.run_ruby();self.assertEqual(0,proc.returncode,proc.stdout+proc.stderr)
        ids={r['id'] for r in evidence.read(out/'results.json')['tests']}
        self.assertEqual({'ActualRuntimeTest#test_existing','ActualRuntimeTest#test_spawn_child'},ids)
    def test_real_skip_classification_is_recorded(self):
        with (self.root/'test/a_test.rb').open('a') as f:f.write('class ActualRuntimeTest\n def test_skip; skip "review needed"; end\nend\n')
        proc,out=self.run_ruby();row=next(r for r in evidence.read(out/'results.json')['tests'] if r['outcome']=='skip');self.assertEqual(['Minitest::Skip'],row['skip_classes']);self.assertTrue(row['skip_reason_sha256'])

class ProvenanceTest(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup);self.root=pathlib.Path(self.temp.name);(self.root/'app').mkdir();(self.root/'app/x.rb').write_text('original')
        subprocess.run(['git','init','-q'],cwd=self.root,check=True);subprocess.run(['git','add','.'],cwd=self.root,check=True);subprocess.run(['git','-c','user.name=QA','-c','user.email=qa@example.invalid','commit','-qm','fixture'],cwd=self.root,check=True)
        self.source=evidence.git(self.root,'rev-parse','HEAD').decode().strip();self.fp=evidence.fingerprint(self.root)
        self.receipt={'source_sha':self.source,'source_tree':evidence.git(self.root,'rev-parse','HEAD^{tree}').decode().strip(),'source_digest':self.fp['digest'],'source_files':self.fp['files'],'overlay':{}}
    def test_source_fingerprint_accepts_exact_snapshot(self):evidence.verify_source(self.root,self.receipt)
    def test_forged_manifest_rejected(self):
        self.receipt['source_files']['app/x.rb']='a'*64
        with self.assertRaises(ValueError):evidence.verify_source(self.root,self.receipt)
    def test_wrong_source_tree_rejected(self):
        self.receipt['source_tree']='0'*40
        with self.assertRaises(ValueError):evidence.verify_source(self.root,self.receipt)
    def test_complete_evidence_checksums_verified(self):
        d=self.root/'evidence';d.mkdir();evidence.atomic(d/'results.json',{'tests':[result('A#a')]});evidence.atomic(d/'receipt.json',{'status':'complete','artifacts':{'results.json':evidence.sha((d/'results.json').read_bytes())}})
        evidence.verify_artifacts(d);(d/'results.json').write_text('{}')
        with self.assertRaises(ValueError):evidence.verify_artifacts(d)
    def test_incomplete_evidence_rejected(self):
        d=self.root/'evidence';d.mkdir();evidence.atomic(d/'receipt.json',{'status':'running'})
        with self.assertRaises(ValueError):evidence.verify_artifacts(d)
if __name__=='__main__':unittest.main()
