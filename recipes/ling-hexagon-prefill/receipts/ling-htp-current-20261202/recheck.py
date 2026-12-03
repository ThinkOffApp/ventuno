# Re-run of the 21 Nov 2026 Hexagon card bench (ling-htp-r2-card-20261121.py), 2 Dec 2026.
# Differences: services are NOT stopped, CPU mask is 0-3 (fast cores after the 2 Dec boot), qcom-stage dir dropped from LD_LIBRARY_PATH (it no longer exists).
import pathlib,subprocess,time,json,threading,os,resource,hashlib,re,traceback,sys
h=pathlib.Path.home();lib=h/".local/share/geniex-v0.9.3/llama_cpp";env=dict(os.environ,LD_LIBRARY_PATH=str(lib)+":"+str(lib.parent));out=h/"ling-htp-current-20261202"
model="MODEL.gguf";MASK="0-3"
receipt={"date":"2026-12-02","mask":MASK,"services_stopped":False,"runtime_sha256":{f:hashlib.sha256((lib/f).read_bytes()).hexdigest() for f in ["libggml-base.so","libggml.so","libggml-hexagon.so"]},"records":[],"complete":False}
def save(): (out/"receipt.json").write_text(json.dumps(receipt,indent=2))
def run(label,binary,args):
 cmd=["taskset","-c",MASK,str(h/binary),*args];start=time.monotonic();before=resource.getrusage(resource.RUSAGE_CHILDREN);load=open("/proc/loadavg").read().split()[0]
 p=subprocess.Popen(cmd,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,env=env);timer=threading.Timer(240,p.kill);timer.start();stop=threading.Event();low=[];rss=[];av=[]
 def guard():
  while not stop.wait(.25):
   available=int(pathlib.Path("/proc/meminfo").read_text().split("MemAvailable:")[1].split()[0]);av.append(available)
   try:rss.append(int(pathlib.Path(f"/proc/{p.pid}/status").read_text().split("VmRSS:")[1].split()[0]))
   except (OSError,IndexError):pass
   if available<786432:low.append(available);p.kill();return
 th=threading.Thread(target=guard,daemon=True);th.start();lines=[];marks={};times=[]
 try:
  for raw in iter(p.stdout.readline,b""):
   now=time.monotonic_ns();line=raw.decode(errors="replace");lines.append(line)
   if line.startswith("BEGIN "):
    _,ph,rep=line.split();marks[(ph,rep)]=now
   if line.startswith("END "):
    _,ph,rep,*rest=line.split();ns=now-marks[(ph,rep)];times.append({"phase":ph,"repeat":int(rep),"external_tps":(512 if ph=="pp512" else 128)*1e9/ns,"internal":rest})
  rc=p.wait()
 finally:timer.cancel();stop.set();th.join(1)
 text="".join(lines);(out/(label+".log")).write_text(text);after=resource.getrusage(resource.RUSAGE_CHILDREN)
 row={"label":label,"binary_sha256":hashlib.sha256((h/binary).read_bytes()).hexdigest(),"command":cmd,"returncode":rc,"process_s":time.monotonic()-start,"load_before":load,"times":times,"major_faults":after.ru_majflt-before.ru_majflt,"rss_kib":max(rss) if rss else None,"min_available_kib":min(av) if av else None,"low_guard":low,"setup":re.findall(r"SETUP .*",text),"checks":re.findall(r"CHECK .*",text)}
 receipt["records"].append(row);save();print(json.dumps({k:row[k] for k in ("label","returncode","process_s","low_guard")}),flush=True)
 return rc
prompt="157151,90827,157152,14136,5381,6350,928,156895,157151,39,116171,157152,102141,1099,11028,7912,11,3212,527,3212,11,296,482,3390,810,8025,4614,13,156895,157151,8469,7342,5468,157152,198,156903,156904"
try:
 for mode in ["cpu8","prefill512","both512"]:
  run(mode,"ling-htp-current-20261202/ling-htp-card-bench",[model,mode,str(lib)])
 run("ids-cpu8","ling-htp-current-20261202/ling-cpu-decode",["--fast",model,prompt,"32","4"])
 run("ids-prefill512","ling-htp-current-20261202/ling-cpu-decode",["--fast","--chunk=512","--htp-prefill="+str(lib),model,prompt,"32","4"])
 receipt["complete"]=True
except BaseException as e:receipt["error"]=str(e);traceback.print_exc()
finally:
 save();(out/"DONE").write_text("done\n")
