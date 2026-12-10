"""Parallel UID comparisons. No host polling in the actual waiting intervals."""
import viewport
import sys
from pathlib import Path
import json,subprocess,time,re
out,apks=map(Path,sys.argv[1:3]); condition=sys.argv[3]
modes=['control','retained','gated','coldgate','idleonly','standard','hybrid']
def adb(*args):
    p=subprocess.run(['adb',*map(str,args)],capture_output=True,text=True,timeout=90)
    return (p.stdout+p.stderr).strip()
def shell(*s):return adb('shell',*s)
def mark(label):
    stamp=float(shell('cat','/proc/uptime').split()[0])
    with (out/'gate.tsv').open('a') as f:print(stamp,label,sep='\t',file=f)
def capture(stage):
    mark(stage)
    for args,key in [(('dumpsys','suspend_control_internal'),'suspend'),(('dumpsys','power'),'power'),(('dumpsys','alarm'),'alarms'),(('dumpsys','jobscheduler'),'jobs'),(('dumpsys','batterystats','--checkin'),'battery')]:
        (out/f'{stage}-{key}.txt').write_text(shell(*args))
    records={}
    for m in modes:
        pkg='org.goairplane.'+m; pid=shell('pidof',pkg)
        r=dict(pid=pid,job=shell('cmd','jobscheduler','get-job-state',pkg,71))
        if pid.isdigit():
            r['procstat']=shell('run-as',pkg,'cat','/proc/'+pid+'/stat')
            r['memory']=shell('dumpsys','meminfo','--local',pid)
        for n in shell('run-as',pkg,'ls','files').split():
            if re.fullmatch(r'events-\d+',n):r[n]=shell('run-as',pkg,'cat','files/'+n)
        records[m]=r
    (out/f'{stage}-records.json').write_text(json.dumps(records,indent=2))
shell('settings','put','system','screen_off_timeout','7200000')
shell('settings','put','global','stay_on_while_plugged_in','0')
shell('cmd','connectivity','airplane-mode','disable')
shell('dumpsys','battery','unplug')
shell('locksettings','set-disabled','false')
shell('wm','dismiss-keyguard')
viewport.prepare(out)
for m in modes:assert 'Success' in adb('install','-g',apks/(m+'.apk'))
shell('dumpsys','batterystats','--reset')
for m in modes:
    p='org.goairplane.'+m
    assert 'Status: ok' in shell('am','start','-W','-n',p+'/org.goairplane.optimal.Probe','--el','minMs',300000,'--el','windowMs',5600000)
shell('input','keyevent','KEYCODE_HOME')
viewport.awake(out,'launch completed')
capture('start')
if condition in ['late','cold']:
    time.sleep(420)
if condition=='cold':
    for m in modes:
        pkg='org.goairplane.'+m
        shell('am','kill',pkg)
        pid=shell('pidof',pkg)
        if pid.isdigit():shell('run-as',pkg,'kill','-15',pid)
    time.sleep(3)
viewport.awake(out,'before lock')
capture('before')
mark('lock')
shell('input','keyevent','KEYCODE_SLEEP')
time.sleep(12)
viewport.locked(out)
capture('locked')
# Give OS idleness, min latency, batching, and natural cold starts a meaningful window.
time.sleep(43*60 if condition=='cold' else 13*60 if condition=='before' else 2*60)
capture('end')
shell('dumpsys','battery','reset')
