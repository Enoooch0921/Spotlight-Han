#!/usr/bin/env python3
"""Reproducible local benchmark; no preferences, projects, permissions or network changes."""
import argparse, json, pathlib, subprocess, time, statistics, os
p=argparse.ArgumentParser();p.add_argument('--directory',required=True);p.add_argument('--binary',required=True);p.add_argument('--probe-seconds',type=float,default=20);p.add_argument('--repeats',type=int,default=2);p.add_argument('--probes-only',action='store_true');p.add_argument('--start-repeat',type=int,default=1)
a=p.parse_args();base=pathlib.Path(a.directory).resolve();exe=str(pathlib.Path(a.binary).resolve());root=base/'fixtures';base.mkdir(parents=True,exist_ok=True)
cal=json.loads((base/'calibration.json').read_text());voices=cal['voices']
meta={'started':time.strftime('%Y-%m-%dT%H:%M:%S%z'),'machine':{},'head':subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip(),'conditions':'Battery or external power recorded per sample. Scheduler branch forced in harness only; actual idle/input state is not synthesized. Other apps are left running. Debug production core objects, optimized harness.'}
for k in ['hw.model','machdep.cpu.brand_string','hw.physicalcpu','hw.logicalcpu','hw.memsize']:
 meta['machine'][k]=subprocess.check_output(['sysctl','-n',k],text=True).strip()
(base/'metadata.json').write_text(json.dumps(meta,indent=2))
def read(path):return json.loads(path.read_text())
def run_ocr(name,mode,duration=0):
 out=base/(name+'.json');db=base/'databases'/name
 cmd=[exe,'ocr',mode,str(root),str(db),str(out),str(duration)]
 return subprocess.Popen(cmd,stdout=subprocess.DEVNULL,stderr=open(base/(name+'.stderr.log'),'w')),out
def wait(proc,name):
 try:code=proc.wait(timeout=240)
 except subprocess.TimeoutExpired:proc.terminate();raise RuntimeError(name+' exceeded bounded trial time')
 if code:raise RuntimeError(name+' failed: '+str(code))
def brief(path):
 r=read(path);s=r['samples'];first,last=s[0],s[-1];elapsed=last['time']-first['time'];cpu=last['cpuSeconds']-first['cpuSeconds'];energy=last['energyJoules']-first['energyJoules']
 return {'name':path.stem,'seconds':round(elapsed,3),'pages':r['pages'],'cpu_pct':round(cpu/elapsed*100,2),'energy_j':round(energy,3),'attributed_w':round(energy/elapsed,3),'peak_footprint_mb':round(max(v['footprintMB'] for v in s),1),'issues':r['issues']}
def announce(path):print(json.dumps(brief(path)),flush=True)
if not a.probes_only:
 # Normal battery gating: metadata may be indexed, but no image/page gets OCR.
 proc,out=run_ocr('blocked-policy','blocked');wait(proc,'blocked');announce(out)
 proc,out=run_ocr('baseline-worker','off',15);wait(proc,'baseline');announce(out)
 # Model/process warmup separate from measured equal-work trials.
 proc,out=run_ocr('warmup','idle');wait(proc,'warmup');announce(out)
 for repeat in range(a.start_repeat-1,a.start_repeat-1+a.repeats):
  for mode in (['active','idle'] if repeat%2==0 else ['idle','active']):
   name=f'work-{repeat+1}-{mode}';proc,out=run_ocr(name,mode);wait(proc,name);announce(out);time.sleep(3)
# Paced foreground probes: constant duration; OCR uses fresh indexes to stay busy.
for repeat in range(a.start_repeat-1,a.start_repeat-1+a.repeats):
 order=['off','active','idle'] if repeat%2==0 else ['idle','active','off']
 for kind in ['audio','video']:
  for mode in order:
   name=f'probe-{repeat+1}-{kind}-{mode}';probeout=base/(name+'.json')
   cmd=[exe,'probe',kind,str(probeout),str(a.probe_seconds),str(voices)]
   fg=subprocess.Popen(cmd,stdout=subprocess.DEVNULL,stderr=open(base/(name+'.stderr.log'),'w'))
   time.sleep(1)
   ocr,out=run_ocr(name+'-ocr',mode,max(1,a.probe_seconds-2))
   wait(fg,name);wait(ocr,name+'-ocr');r=read(probeout);cost=sorted(r['processingMs']);late=sorted(r['startLateMs'])
   def q(v,f):return v[min(len(v)-1,int((len(v)-1)*f))]
   print(json.dumps({'name':name,'work_p50_ms':q(cost,.5),'work_p95_ms':q(cost,.95),'work_p99_ms':q(cost,.99),'late_p99_ms':q(late,.99),'missed_slots':r['missedSlots'],'completed':r.get('completedBlocks',r.get('completedFrames'))}),flush=True)
   time.sleep(3)
print('COMPLETE',flush=True)
