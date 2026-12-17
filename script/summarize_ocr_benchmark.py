#!/usr/bin/env python3
"""Summarize local raw samples; figures use matplotlib, raw data contains no personal files."""
import argparse,json,pathlib,statistics
p=argparse.ArgumentParser();p.add_argument('directory');p.add_argument('output');a=p.parse_args()
b=pathlib.Path(a.directory);out=pathlib.Path(a.output);out.mkdir(parents=True,exist_ok=True)
def percentile(v,q):
 v=sorted(v);return v[min(len(v)-1,int((len(v)-1)*q))] if v else None
def summarize(d):
 s=d['samples'];first,last=s[0],s[-1];dt=last['time']-first['time']
 rates=[(y['cpuSeconds']-x['cpuSeconds'])/(y['time']-x['time'])*100 for x,y in zip(s,s[1:]) if y['time']-x['time']>=.1]
 return {'duration_s':dt,'pages':d['pages'],'cpu_mean_pct':(last['cpuSeconds']-first['cpuSeconds'])/dt*100,
 'cpu_peak_sample_pct':max(rates) if rates else None,'cpu_p95_pct':percentile(rates,.95),
 'physical_peak_mb':max(x['footprintMB'] for x in s),'neural_outside_physical_peak_mb':max(x['neuralMB'] for x in s),
 'combined_peak_mb':max(x['footprintMB']+x['neuralMB'] for x in s),
 'cpu_energy_j':last['energyJoules']-first['energyJoules'],
 'cpu_attributed_w':(last['energyJoules']-first['energyJoules'])/dt,
 'cpu_j_per_page':(last['energyJoules']-first['energyJoules'])/d['pages'] if d['pages'] else None,
 'power_states':sorted(set(x['power'] for x in s)),'thermal_states':sorted(set(x['thermal'] for x in s)),
 'battery_start':first['batteryPercent'],'battery_end':last['batteryPercent'],'errors':d['issues'],
 'counter_errors':sorted(set(x['sampleError'] for x in s))}
results={'equal_work':{},'foreground':{},'baseline':{}}
for path in sorted(b.glob('work-*.json')):results['equal_work'][path.stem]=summarize(json.loads(path.read_text()))
for name in ['blocked-policy','baseline-worker']:
 path=b/(name+'.json')
 if path.exists():results['baseline'][name]=summarize(json.loads(path.read_text()))
battery=[]
if (b/'battery-system.ndjson').exists():
 for line in (b/'battery-system.ndjson').read_text().splitlines():
  try:battery.append(json.loads(line))
  except json.JSONDecodeError:pass
for path in sorted(b.glob('probe-*.json')):
 if path.stem.endswith('-ocr'):continue
 d=json.loads(path.read_text());w=d['processingMs'];late=d['startLateMs'];ocrpath=path.with_name(path.stem+'-ocr.json')
 r={'work_median_ms':percentile(w,.5),'work_p95_ms':percentile(w,.95),'work_p99_ms':percentile(w,.99),
 'late_p99_ms':percentile(late,.99),'missed_slots':d['missedSlots'],'period_ms':d['periodMs'],
 'completed':d.get('completedBlocks',d.get('completedFrames')),'duration_s':d['duration']}
 if ocrpath.exists():r['ocr']=summarize(json.loads(ocrpath.read_text()))
 power=[x['batteryDischargeW'] for x in battery if d['startTime']<=x['time']<=d['endTime'] and x.get('external')==0 and 'batteryDischargeW'in x]
 if power:r['system_battery_w_observed']=statistics.mean(power);r['system_power_sample_n']=len(power)
 results['foreground'][path.stem]=r
if battery:
 values=[v['batteryDischargeW'] for v in battery if 'batteryDischargeW'in v and v.get('external')==0]
 results['battery_observation']={'min_w':min(values),'max_w':max(values),'mean_w':statistics.mean(values),'note':'Whole-machine battery discharge telemetry. Shared with other running apps and sensor update lag: not attributable to OCR.'}
(out/'summary.json').write_text(json.dumps(results,ensure_ascii=False,indent=2)+'\n')
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
plt.rcParams.update({'font.size':10,'axes.spines.top':False,'axes.spines.right':False})
fig,axes=plt.subplots(3,1,figsize=(10,9),sharex=True)
colors={'active':'#2d6cdf','idle':'#d05f25'}
for path in sorted(b.glob('work-*.json')):
 d=json.loads(path.read_text());s=d['samples'];t0=s[0]['time'];mode=d['mode'];rate=[];tt=[]
 for x,y in zip(s,s[1:]):
  if y['time']-x['time']>=.1:tt.append(y['time']-t0);rate.append((y['cpuSeconds']-x['cpuSeconds'])/(y['time']-x['time'])*100)
 label=path.stem.replace('work-','Run ')
 axes[0].plot(tt,rate,color=colors[mode],alpha=.8,lw=1,label=label)
 axes[1].plot([v['time']-t0 for v in s],[v['footprintMB']+v['neuralMB'] for v in s],color=colors[mode],lw=1)
 axes[2].plot([v['time']-t0 for v in s],[v['energyJoules']-s[0]['energyJoules'] for v in s],color=colors[mode],lw=1)
axes[0].set_ylabel('CPU % (100% = one core)');axes[0].legend(loc='upper right')
axes[1].set_ylabel('Physical + neural MB')
axes[2].set_ylabel('Attributed CPU energy (J)');axes[2].set_xlabel('Elapsed seconds')
for ax in axes:ax.grid(alpha=.2)
fig.suptitle('Spotlight Han OCR: fixed active vs idle scheduler branches\nM1 Pro / battery / 12 synthetic pages / other apps running',fontsize=13)
fig.tight_layout();fig.savefig(out/'ocr-comparison.png',dpi=160);plt.close(fig)
if results['foreground']:
 fig,axes=plt.subplots(1,2,figsize=(10,4))
 for ax,kind,title in zip(axes,['audio','video'],['128-sample DSP probe','4K30 filter probe']):
  names=[];vals=[]
  for mode in ['off','active','idle']:
   found=[r['work_p95_ms'] for k,r in results['foreground'].items() if f'-{kind}-{mode}' in k]
   if found:names.append(mode);vals.append(statistics.mean(found))
  ax.bar(names,vals,color=['#8b949e','#2d6cdf','#d05f25'][:len(vals)]);ax.set_title(title);ax.set_ylabel('Processing p95 (ms)');ax.grid(axis='y',alpha=.2)
 fig.suptitle('Synthetic foreground timing — not Logic / Final Cut dropouts')
 fig.tight_layout();fig.savefig(out/'foreground-probes.png',dpi=160);plt.close(fig)
print(json.dumps(results,ensure_ascii=False,indent=2))
