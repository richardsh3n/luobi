from pathlib import Path
import base64,subprocess as sp,json,sys,os,time,shutil,uuid
folder=Path(sys.argv[1]);exe=folder/'run'
source=Path(sys.argv[2]).resolve() if len(sys.argv)>=3 else None
images=Path(os.environ['LUOBI_CAPTURE']) if 'LUOBI_CAPTURE' in os.environ else None
def invoke(*extra,**kw):return sp.Popen([str(exe),*map(str,extra)],**kw)
def cli(verb,**payload):
    proc=sp.run([str(exe),'--cli',verb],input=json.dumps(payload),capture_output=True,text=True,timeout=25)
    assert proc.returncode==0,(verb,proc.stdout,proc.stderr)
    return json.loads(proc.stdout)
seq=0
def rpc(method,params):
    global seq
    seq+=1
    client.stdin.write(json.dumps(dict(jsonrpc='2.0',id=seq,method=method,params=params))+'\n')
    client.stdin.flush()
    r=json.loads(client.stdout.readline())
    assert r['id']==seq and 'result' in r,r
    return r['result']
def call(verb, failure=False,**args):
    r=rpc('tools/call',dict(name='luobi_'+verb,arguments=args))
    assert bool(r.get('isError'))==failure,(verb,args,str(r)[:460])
    if failure:return r
    if verb=='preview':
        image=[t for t in r['content'] if t['type']=='image'];assert image and base64.b64decode(image[0]['data'])[:4]==b'\x89PNG'
    return json.loads(r['content'][0]['text'])
def wait(f):
    for x in range(240):
        assert ui.poll() is None,ui.returncode
        if (folder/f).exists():return
        time.sleep(.05)
    raise RuntimeError("No "+f)
def step(v):
    temp=folder/'next';temp.write_text(v);temp.rename(folder/'step')
    wait('done');(folder/'done').unlink()
    if v.startswith('capture') and images:
        images.mkdir(parents=True,exist_ok=True);shutil.copy2(folder/(v+'.png'),images/(v+'.png'))
def ready():
    for _ in range(80):
        data=call('current')
        if not data.get('rendering'):return data
        time.sleep(.05)
    raise RuntimeError("Still rendering")
assert cli('current')['connected']==False
extra=[source] if source else []
ui=invoke('--shots',folder,*extra)
client=invoke('--mcp',stdin=sp.PIPE,stdout=sp.PIPE,text=True)
try:
    wait('ready')
    rpc('initialize',dict(protocolVersion='2025-11-25',capabilities={},clientInfo={'name':'LuobiQA','version':'1'}))
    assert len(rpc('tools/list',{})['tools'])==8
    data=ready()
    assert data['connected'] and data['editable'] and not data['hardware_control'] and data['page']==1,data
    key=data['draft_id']
    assert cli('current')['draft_id']==key and data['page_status']['valid']
    def act(a,k=key,f=False,**args):return call('focus',failure=f,draft_id=k,action=a,**args)
    print("LIVE active",data['page_format'],data['page_status'],flush=True)
    if images:step('captureWelcome')
    a=data['reference_mm']['a'];p=data['first_ink_mm']['paper'];ds=data['first_ink_mm']['from_a']
    assert all(abs(x-y-z)<1e-6 for x,y,z in zip(p,a,ds))
    first=act('first_ink')
    assert first['start_markers'] and first['draft_id']==key and not first['dirty']
    if source:
        assert first['first_ink_mm']['field']=='实验一目的' and a[1]>0 and p[1]>100
    if images:step('captureStart')
    assert not act('ink')['start_markers']
    act('zoom',zoom=1.5);assert ready()['zoom']==1.5
    act('fit');assert ready()['zoom']==1
    for view in ['original','ink','compare']:assert act(view)['view']==view
    act('undo',f=True);act('redo',f=True)
    act('page',page=99,f=True);act('page',k=str(uuid.uuid4()),page=1,f=True)
    act('zoom',zoom=8,f=True)
    if data['pages']>1:
        act('page',page=2);assert ready()['page']==2
        act('page',page=1);assert ready()['page']==1
    act('replay');assert ready()['playing'];act('compare')
    step('modal');assert not call('current')['editable'];act('zoom',zoom=2,f=True)
    step('clear');assert ready()['draft_id']==key
    assert call('templates',draft_id=key)['pages']
    call('preview',draft_id=key,page=1,max_edge=700)
    fmt=dict(pen_rhythm=True,nib=0.32,size=4.7,pitch=7.9)
    args=dict(draft_id=key,page_edits=[dict(page=1,format=fmt)])
    if source:
        args['fields']=[dict(field="实验一目的",text="保持节气门开度不变，观察转速与转矩、功率和燃油消耗率之间的关系。")]
    else:args['page_edits'][0]['text']='把这段改成写在下一张的第一行。'
    edit=call('compose',**args)
    target=edit['draft_id'];assert edit['source_id']==key and edit['layout_ok']
    assert call('preflight',draft_id=target)['layout_ok']
    act('apply',target_id=str(uuid.uuid4()),f=True)
    alternate=call('compose',template='plain',text='与手稿无关的文件。')['draft_id']
    act('apply',target_id=alternate,f=True)
    assert call('current')['draft_id']==key
    receipt=act('apply',target_id=target)
    assert receipt['draft_id']==target and receipt['dirty'] and receipt['history']['undo'],receipt
    assert ready()['page_format']['nib']==.32
    act('apply',target_id=target,f=True)
    if images:
        step('prompt');step('captureUpdated')
    newest=act('undo',k=target)['draft_id']
    assert newest not in [key,target] and ready()['history']['redo']
    newest=act('redo',k=newest)['draft_id']
    assert ready()['page_format']['size']==4.7
    act('undo',k=newest);fresh=ready()['draft_id']
    assert call('templates',draft_id=key)['pages']==call('templates',draft_id=fresh)['pages']
    if images:
        step('welcome');step('clearNotice')
        assert act('ink',k=fresh)['view']=='ink'
        step('captureInkOnly')
        assert act('compare',k=fresh)['view']=='compare'
        step('captureAligned');step('prompt');step('captureWorking')
        step('welcome');step('start');step('captureGuide')
    step('local');act('fit',k=fresh,f=True)
    assert ready()['draft_id']!=fresh
    if images:
        step('welcome');step('small');step('captureCompact')
    step('disable');assert not cli('current')['connected']
    step('enable');assert ready()['connected']
    step('new');assert not call('current')['connected']
    print(f'PASS {seq} RPC calls + CLI. Live port, isolated state, view, edit, apply, stale, block, undo, switch and stop.',flush=True)
finally:
    client.stdin.close()
    try:client.wait(timeout=6)
    except:client.terminate()
    (folder/'step').write_text('end')
    try:ui.wait(timeout=5)
    except:ui.terminate()
