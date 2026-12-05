"""Source-bound evidence and guarded execution, shared I/O only (no planner)."""
import hashlib,json,os,pathlib,re,subprocess,tempfile,time,datetime,functools
PATHS=['test/controllers','test/docs','test/helpers','test/integration','test/jobs','test/mailers',
       'test/models','test/presenters','test/queries','test/scripts','test/serializers','test/services',
       'test/shared','test/tasks','test/test_hygiene','test/foreign_key_ordered_fixtures_test.rb']

def sha(data):return hashlib.sha256(data).hexdigest()
def packed(value):return json.dumps(value,sort_keys=True,separators=(',',':')).encode()
def read(path):return json.loads(pathlib.Path(path).read_text())
def git(root,*args):return subprocess.check_output(['git','-C',str(root),*args],stderr=subprocess.PIPE)
def atomic(path,value):
    path=pathlib.Path(path);path.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent,delete=False,mode='wb') as f:
        f.write(packed(value)+b'\n');f.flush();os.fsync(f.fileno());temp=f.name
    os.replace(temp,path)
def documented(path):return path.startswith('docs/') or path in ('README.md','AGENTS.md')
def fingerprint(root):
    files=git(root,'ls-files','-z').decode().split('\0')
    result={p:sha((root/p).read_bytes()) for p in files if p and not documented(p) and (root/p).is_file()}
    return {'files':result,'digest':sha(packed(result))}
def rows(raw):
    items=raw.get('tests');seen={}
    if not isinstance(items,list):raise ValueError('Missing test reporter')
    for row in items:
        name=row.get('id')
        if not isinstance(name,str) or '#' not in name or name in seen:raise ValueError('Invalid/duplicate runtime ID')
        seen[name]=row
    if not seen:raise ValueError('Empty runtime inventory/results')
    return seen

def inventory(artifact,root,source):
    receipt=read(artifact/'receipt.json');data=read(artifact/'inventory.json');index=rows(data)
    if receipt['kind']!='discovery' or receipt['source_sha']!=source:raise ValueError('Inventory source/collection mismatch')
    if data.get('collection')!='runtime_discovery_without_execution':raise ValueError('Not runtime discovery')
    log=(artifact/'run.log').read_text()
    summaries=re.findall(r'(?m)^\d+ runs, \d+ assertions, \d+ failures, \d+ errors, \d+ skips\s*$',log)
    if len(summaries)!=1 or not summaries[0].strip()=='0 runs, 0 assertions, 0 failures, 0 errors, 0 skips' or '# Running:' not in log or 'Finished in ' not in log:
        raise ValueError('Incomplete/nonzero discovery')
    if re.search(r'(?im)^(?:error|fatal|traceback):|^rake aborted!',log):raise ValueError('Discovery failure indicator')
    if receipt['exit'] not in (0,1):raise ValueError('Invalid discovery exit')
    for name,row in index.items():
        p=row.get('file','');parts=pathlib.PurePosixPath(p)
        if not p.startswith('test/') or '..' in parts.parts or parts.is_absolute():raise ValueError('Unsafe inventory source')
        source_bytes=git(root,'show',source+':'+p)
        if sha(source_bytes)!=row['source_sha256']:raise ValueError('Stale runtime source: '+p)
        if not row.get('definition_files') or not isinstance(row['definition_files'],list):raise ValueError('Missing class definition context')
        for context in row['definition_files']:
            if not context.startswith('test/') or '..' in pathlib.PurePosixPath(context).parts:raise ValueError('Unsafe class context')
    verify_artifacts(artifact)
    verify_source(root,receipt)
    return index

def verify_artifacts(directory):
    receipt=read(directory/'receipt.json')
    if receipt.get('status')!='complete':raise ValueError('Incomplete execution receipt')
    for path,digest in receipt['artifacts'].items():
        if pathlib.PurePosixPath(path).name!=path or sha((directory/path).read_bytes())!=digest:raise ValueError('Artifact checksum mismatch')
    return receipt

@functools.lru_cache(maxsize=16)
def committed_manifest(root,source):
    entries=git(root,'ls-tree','-r','-z',source).split(b'\0');wanted=[]
    for entry in filter(None,entries):
        meta,name=entry.split(b'\t',1);path=name.decode();mode,kind,blob=meta.decode().split()
        if not documented(path):
            if kind!='blob' or mode not in ('100644','100755'):raise ValueError('Unsupported source entry')
            wanted.append((path,blob))
    process=subprocess.Popen(['git','-C',str(root),'cat-file','--batch'],stdin=subprocess.PIPE,stdout=subprocess.PIPE)
    result={}
    try:
        for path,blob in wanted:
            process.stdin.write((blob+'\n').encode());process.stdin.flush()
            header=process.stdout.readline().decode().split()
            if len(header)!=3 or header[1]!='blob':raise ValueError('Cannot read pinned source blob')
            size=int(header[2]);data=process.stdout.read(size);assert process.stdout.read(1)==b'\n'
            if len(data)!=size:raise ValueError('Truncated pinned source')
            result[path]=sha(data)
    finally:
        process.stdin.close();process.stdout.close();process.wait()
    return result

def verify_source(root,receipt):
    source=receipt['source_sha']
    if git(root,'rev-parse',source+'^{tree}').decode().strip()!=receipt['source_tree']:raise ValueError('Source tree receipt mismatch')
    expected=dict(committed_manifest(str(root),source))
    for path,value in receipt.get('overlay',{}).items():
        if path not in expected or not re.fullmatch('[a-f0-9]{64}',value):raise ValueError('Invalid overlay provenance')
        expected[path]=value
    if receipt['source_files']!=expected or receipt['source_digest']!=sha(packed(expected)):raise ValueError('Source fingerprint does not describe pinned implementation/overlay')

def legacy_fixture(root):
    for candidate in (root/'master/footlight-condenser',root.parent/'master/footlight-condenser'):
        if candidate.is_dir():
            if git(candidate,'status','--porcelain','--untracked-files=no').strip():raise ValueError('Read-only legacy fixture has changed')
            return {'source_sha':git(candidate,'rev-parse','HEAD').decode().strip(),
                    'source_tree':git(candidate,'rev-parse','HEAD^{tree}').decode().strip()}
    return None

def local_host(environ):
    host=environ.get('PGHOST') or '127.0.0.1'
    if host not in ('127.0.0.1','/var/run/postgresql'):raise ValueError('Only guarded local PostgreSQL transports are permitted')
    if any(environ.get(k) for k in ('PGHOSTADDR','DATABASE_URL','TEST_DATABASE_URL')):raise ValueError('Unset inherited database routing overrides')
    return host

def environment(root,port,db,host='127.0.0.1'):
    version=lambda args:subprocess.check_output(args,cwd=root,text=True).strip()
    pg_env={k:v for k,v in os.environ.items() if k not in ('PGHOSTADDR','PGDATABASE','PGOPTIONS','PGSERVICE','PGSERVICEFILE')}
    info=subprocess.check_output(['psql','-X','-v','ON_ERROR_STOP=1','-h',host,'-p',str(port),'-U',os.environ.get('USER','agent'),'-d',db,'-At','-c',
     "SELECT current_database(),current_user,current_setting('server_version'),(SELECT system_identifier FROM pg_control_system()),(SELECT oid FROM pg_database WHERE datname=current_database());"],cwd=root,env=pg_env,text=True).strip()
    return {'ruby':version(['ruby','-v']),'bundler':version(['bundle','-v']),'node':version(['node','--version']),
      'postgres_version':info.split('|')[2],'schema':sha((root/'db/schema.rb').read_bytes()),
      'gem_lock':sha((root/'Gemfile.lock').read_bytes()),'runtime_options':{k:os.environ.get(k) for k in ('TZ','LANG','LC_ALL','RAILS_MAX_THREADS')},
      'database_identity':info,'database':db,'port':port,'host':host,'legacy_fixture':legacy_fixture(root),
      'built_assets':{str(p.relative_to(root)):sha(p.read_bytes()) for p in sorted((root/'app/assets/builds').glob('*')) if p.is_file()},
      'resolved_gems':version(['bundle','exec','ruby','-e','require "bundler"; puts Bundler.load.specs.map { |s| "#{s.name}=#{s.version}" }.sort'])}

def execute(root,source,contracts,db,port,out,kind,selection=None,overlay=None):
    root=root.resolve();out=out.resolve();contracts=contracts.resolve();overlay=overlay or {}
    host=local_host(os.environ)
    if out.exists():raise ValueError('Evidence exists; verify it or use a new attempt')
    if git(root,'rev-parse','HEAD').decode().strip()!=source:raise ValueError('Checkout SHA mismatch')
    # All tracked source changes must be the explicitly approved controlled overlay.
    dirty=set(git(root,'diff','--name-only',source).decode().splitlines())
    if dirty!=set(overlay):raise ValueError('Unapproved working-source differences')
    for path,expected in overlay.items():
        if sha((root/path).read_bytes())!=expected:raise ValueError('Fault-overlay source mismatch')
    untracked=[p for p in git(root,'ls-files','--others','--exclude-standard').decode().splitlines() if not documented(p) and '__pycache__' not in pathlib.PurePosixPath(p).parts]
    if legacy_fixture(root) is not None:
        untracked=[p for p in untracked if p!='master/footlight-condenser/']
    if untracked:raise ValueError('Untracked source is not qualified: '+str(untracked))
    before=fingerprint(root);envinfo=environment(root,port,db,host)
    contract=contracts/'script/ci/regression_contract.rb'
    provenance={'source_sha':source,'source_tree':git(root,'rev-parse',source+'^{tree}').decode().strip(),
      'source_digest':before['digest'],'source_files':before['files'],'overlay':overlay,
      'contract_sha256':sha(contract.read_bytes()),'environment':envinfo,'kind':kind,'status':'running',
      'started_at':datetime.datetime.now(datetime.timezone.utc).isoformat()}
    out.mkdir(parents=True);atomic(out/'receipt.json',provenance)
    env={k:v for k,v in os.environ.items() if not k.startswith(('REGRESSION_','CONDENSER_AUDIT_','CONDENSER_CLUSTER_','CONDENSER_TEST_INVENTORY'))}
    if env.get('RUBYOPT'):raise ValueError('Unset inherited RUBYOPT; contract loading is explicit')
    env.pop('REGRESSION_OWNER_PID',None)
    env.update(RUBYOPT='-rbundler/setup -r'+str(contract),REGRESSION_ROOT=str(root),REGRESSION_RESULTS=str(out/'results.json'))
    if kind=='discovery':env['REGRESSION_INVENTORY']=str(out/'inventory.json')
    if selection is not None:
        atomic(out/'selection.json',{'test_ids':sorted(selection)});env['REGRESSION_SELECTION']=str(out/'selection.json')
    cmd=['bash','script/run_local_tests.sh','--pghost',host,'--pgport',str(port),'--db',db,'--',*PATHS,'--seed','20261205']
    if kind=='discovery':cmd+=['-n','/\\A__inventory_only_no_test__\\z/']
    started=time.monotonic()
    try:
        with (out/'run.log').open('w') as log:ret=subprocess.run(cmd,cwd=root,env=env,stdout=log,stderr=subprocess.STDOUT)
        if fingerprint(root)!=before:raise ValueError('Source changed during execution')
        if legacy_fixture(root)!=envinfo['legacy_fixture']:raise ValueError('Legacy fixture changed during execution')
        data=read(out/'results.json');count=len(data.get('tests',[]))
        if kind=='discovery':
            if count or ret.returncode not in (0,1):raise ValueError('Discovery executed tests or failed before discovery')
        else:
            found=rows(data)
            if selection is not None and set(found)!=set(selection):raise ValueError('Executed IDs differ from selection')
            failures={i for i,r in found.items() if r['outcome'] in ('failure','error')}
            if bool(ret.returncode)!=bool(failures):raise ValueError('Exit status disagrees with actual outcomes')
        artifacts={p.name:sha(p.read_bytes()) for p in out.iterdir() if p.is_file() and p.name!='receipt.json'}
        atomic(out/'receipt.json',{**provenance,'status':'complete','command':cmd,'exit':ret.returncode,'wall_seconds':time.monotonic()-started,'artifacts':artifacts,'completed_at':datetime.datetime.now(datetime.timezone.utc).isoformat()})
        return ret.returncode
    except BaseException as error:
        atomic(out/'receipt.json',{**provenance,'status':'incomplete','exception_type':type(error).__name__});raise
