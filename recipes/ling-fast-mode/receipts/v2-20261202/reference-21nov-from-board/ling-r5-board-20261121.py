import pathlib,subprocess,time,json,threading,os,resource,hashlib,re,traceback
h=pathlib.Path.home();out=h/'ling-r5-board-20261121';out.mkdir(exist_ok=False)
model='/mnt/nvme/models/Ling-3.0-tiny-Q4_K_M.gguf'
assert json.loads((h/'ventuno-lcd/voice/state.json').read_text())['state']=='idle'
units=['ventuno-voice.service','ling-tensorfold-q4-cache.service'];active=[u for u in units if subprocess.run(['systemctl','--user','is-active','--quiet',u]).returncode==0]
receipt={'base':'3be105228a8925e19f56e04c35220a9693dd6382','candidate':'uncommitted own shared-block-unpack; source hashes supplied separately','records':[],'complete':False,'restored':False}
def save(): (out/'receipt.json').write_text(json.dumps(receipt,indent=2))
def run(label,binary,args):
 remaining=deadline-time.monotonic();assert remaining>1,'window expired'
 cmd=['taskset','-c','0,3,5,7',str(h/binary),*args];start=time.monotonic();before=resource.getrusage(resource.RUSAGE_CHILDREN);p=subprocess.Popen(cmd,stdout=subprocess.PIPE,stderr=subprocess.STDOUT);timer=threading.Timer(min(240,remaining),p.kill);timer.start();stop=threading.Event();low=[];rss=[];av=[]
 def guard():
  while not stop.wait(.25):
   available=int(pathlib.Path('/proc/meminfo').read_text().split('MemAvailable:')[1].split()[0]);av.append(available)
   try:rss.append(int(pathlib.Path(f'/proc/{p.pid}/status').read_text().split('VmRSS:')[1].split()[0]))
   except (OSError,IndexError):pass
   if available<786432:low.append(available);p.kill();return
 th=threading.Thread(target=guard,daemon=True);th.start();lines=[];marks={};times=[]
 try:
  for raw in iter(p.stdout.readline,b''):
   now=time.monotonic_ns();line=raw.decode();lines.append(line)
   if line.startswith('BEGIN '):
    _,phase,rep=line.split();marks[(phase,rep)]=now
   if line.startswith('END '):
    _,phase,rep,*rest=line.split();ns=now-marks[(phase,rep)];times.append({'phase':phase,'repeat':int(rep),'external_ns':ns,'external_tps':(512 if phase=='pp512' else 128)*1e9/ns,'internal':rest})
  rc=p.wait()
 finally:timer.cancel();stop.set();th.join(1)
 text=''.join(lines);(out/(label+'.log')).write_text(text);after=resource.getrusage(resource.RUSAGE_CHILDREN)
 row={'label':label,'binary_sha256':hashlib.sha256((h/binary).read_bytes()).hexdigest(),'command':cmd,'returncode':rc,'process_s':time.monotonic()-start,'times':times,'major_faults':after.ru_majflt-before.ru_majflt,'inblock':after.ru_inblock-before.ru_inblock,'rss_kib':max(rss) if rss else None,'min_available_kib':min(av) if av else None,'low_guard':low,'profile':re.findall(r'PROFILE .*',text)}
 receipt['records'].append(row);save();print(json.dumps(row),flush=True);assert rc==0,(label,rc,text[-1500:]);return text
try:
 for u in active:subprocess.run(['systemctl','--user','stop',u],check=True,timeout=45)
 deadline=time.monotonic()+600
 run('profile-base','ling-r5-profile-base',[model,'prefill'])
 run('profile-new','ling-r5-profile-new',[model,'prefill'])
 base=run('trace-base','ling-r4-final-card-bench',[model,'trace-prefill'])
 new=run('trace-new','ling-r5-card-bench',[model,'trace-prefill'])
 def trace(text):return {(m[0],int(m[1])):(m[2],m[3],m[4]) for m in re.findall(r'STATE_TRACE (\w+) (\d+) logits=(\w+) state=(\w+) last=(\w+)',text)}
 b=trace(base);n=trace(new);receipt['trace_records']=len(b);receipt['full_logit_state_parity']=len(b)==192 and b==n;save();assert receipt['full_logit_state_parity'],'trace mismatch'
 run('card-new','ling-r5-card-bench',[model,'prefill'])
 prompt=[157151,90827,157152,14136,5381,6350,928,156895,157151,39,116171,157152,102141,1099,11028,7912,11,3212,527,3212,11,296,482,3390,810,8025,4614,13,156895,157151,8469,7342,5468,157152,198,156903,156904]
 text=run('decode-new','ling-r5-candidate-decode',['--fast',model,','.join(map(str,prompt)),'32','4'])
 ids=re.search(r'generated:\s*([\d ]+)',text);receipt['generated_ids']=list(map(int,ids[1].split())) if ids else None;assert receipt['generated_ids'] and len(receipt['generated_ids'])==32
 receipt['complete']=True
except BaseException as e:receipt['error']=str(e);traceback.print_exc();raise
finally:
 for u in reversed(active):subprocess.run(['systemctl','--user','start',u],check=True,timeout=45)
 receipt['restored']=all(subprocess.run(['systemctl','--user','is-active','--quiet',u]).returncode==0 for u in active);save();print('restored='+str(receipt['restored']),flush=True)
