import json,pathlib,subprocess,sys,tempfile,unittest
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[2]/'script/ci'))
from choose_incremental_baseline import choose
from controlled_regression_fault import mutate

class ManualTriggerTest(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup);self.root=pathlib.Path(self.temp.name)
        self.run_git('init','-q');(self.root/'source').write_text('baseline');self.run_git('add','.');self.commit('base');self.base=self.run_git('rev-parse','HEAD')
        (self.root/'source').write_text('candidate');self.run_git('add','.');self.commit('head');self.head=self.run_git('rev-parse','HEAD');self.tag='ci/advisory-rails/unique-unit'
    def run_git(self,*args):return subprocess.check_output(['git',*args],cwd=self.root,stderr=subprocess.DEVNULL,text=True).strip()
    def commit(self,message):self.run_git('-c','user.name=QA','-c','user.email=qa@example.invalid','commit','-qm',message)
    def annotate(self,config):self.run_git('-c','user.name=QA','-c','user.email=qa@example.invalid','tag','-a',self.tag,'-m',json.dumps(config))
    def test_explicit_baseline_is_source_bound_and_not_a_code_constant(self):
        self.annotate({'baseline_sha':self.base,'purpose':'advisory trial'});d=choose(self.root,'refs/tags/'+self.tag,self.base);self.assertEqual(self.base,d['baseline_sha']);self.assertEqual(self.head,d['source_sha']);self.assertEqual('explicit_manual_tag',d['basis'])
    def test_lightweight_tag_uses_real_merge_base(self):
        self.run_git('tag',self.tag);self.assertEqual(self.base,choose(self.root,'refs/tags/'+self.tag,self.base)['baseline_sha'])
    def test_invalid_sha_is_rejected_without_shell_interpolation(self):
        self.annotate({'baseline_sha':'$(false)'})
        with self.assertRaises(ValueError):choose(self.root,'refs/tags/'+self.tag,self.base)
    def test_wrong_tag_target_is_rejected(self):
        self.run_git('tag',self.tag,self.base)
        with self.assertRaises(ValueError):choose(self.root,'refs/tags/'+self.tag,self.base)
    def test_unrecognized_configuration_is_rejected(self):
        self.annotate({'baseline_sha':self.base,'ignore_failures':True})
        with self.assertRaises(ValueError):choose(self.root,'refs/tags/'+self.tag,self.base)
    def test_wrong_tag_namespace_is_rejected(self):
        with self.assertRaises(ValueError):choose(self.root,'refs/heads/unrelated',self.base)

class FaultRestorationTest(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup);self.root=pathlib.Path(self.temp.name);(self.root/'app').mkdir();(self.root/'app/a.rb').write_text('guard = true\n')
    def test_fault_restores_exact_bytes_even_on_interruption(self):
        with self.assertRaises(RuntimeError):
            with mutate(self.root,{'file':'app/a.rb','before':'true','after':'false'}) as overlay:
                self.assertEqual(1,len(overlay));self.assertIn('false',(self.root/'app/a.rb').read_text());raise RuntimeError('stop')
        self.assertEqual('guard = true\n',(self.root/'app/a.rb').read_text())
    def test_wrong_source_anchor_rejected(self):
        with self.assertRaises(ValueError):
            with mutate(self.root,{'file':'app/a.rb','before':'absent','after':'false'}):pass
    def test_fault_cannot_escape_application_source(self):
        with self.assertRaises(ValueError):
            with mutate(self.root,{'file':'../external','before':'true','after':'false'}):pass
if __name__=='__main__':unittest.main()
