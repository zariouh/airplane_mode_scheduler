"""One eligible package at a time, repeated and counterbalanced between disposable AVDs."""
from pathlib import Path
import json,random,re,subprocess,sys,time
out,apks=map(Path,sys.argv[1:3])
modes=['control','standard','hybrid','retained','split','gated']
def adb(*args):
    p=subprocess.run(['adb',*map(str,args)],text=True,capture_output=True,timeout=65)
    return (p.stdout+p.stderr).strip()
def shell(*args):return adb('shell',*args)
def snapshot(pkg):
    rec={'elapsed':float(shell('cat','/proc/uptime').split()[0])}
    for suffix in ['',':watch']:
        pid=shell('pidof',pkg+suffix)
        q={'pid':pid}
        if pid.isdigit():
            q['stat']=shell('run-as',pkg,'cat','/proc/'+pid+'/stat')
            q['pss']=shell('dumpsys','meminfo','--local',pid)
        rec['process'+suffix]=q
    rec['job']=shell('cmd','jobscheduler','get-job-state',pkg,71)
    rec['suspend']=shell('dumpsys','suspend_control_internal','--suspend_stats')
    rec['device']=shell('getconf','CLK_TCK')+' '+shell('getconf','PAGESIZE')
    rec['battery']=shell('dumpsys','batterystats','--charged',pkg)
    rec['power']='\n'.join(l for l in shell('dumpsys','power').splitlines() if 'Wake Lock' in l or pkg in l or 'mWakefulness=' in l)
    rec['alarms']='\n'.join(l for l in shell('dumpsys','alarm').splitlines() if pkg in l)
    return rec
for m in modes: assert 'Success' in adb('install','-g',apks/(m+'.apk'))
shell('settings','put','global','stay_on_while_plugged_in','0')
shell('settings','put','system','screen_off_timeout','14400000')
shell('locksettings','set-disabled','false')
shell('cmd','connectivity','airplane-mode','disable')
shell('dumpsys','battery','unplug')
api=int(shell('getprop','ro.build.version.sdk'))
order=modes.copy();random.Random(731).shuffle(order)
if api==36:order.reverse()
for run,m in enumerate(order+list(reversed(order))):
    shell('input','keyevent','KEYCODE_WAKEUP')
    shell('wm','dismiss-keyguard')
    pkg='org.goairplane.'+m
    assert 'Success' in shell('pm','clear',pkg)
    shell('dumpsys','batterystats','--reset')
    assert 'Status: ok' in shell('am','start','-W','-n',pkg+'/org.goairplane.optimal.Probe','--el','minMs',300000,'--el','windowMs',1200000)
    shell('input','keyevent','KEYCODE_HOME')
    time.sleep(20)  # exclude the activity launch and most JIT warm-up
    data={'mode':m,'round':run,'start':snapshot(pkg)}
    time.sleep(405)  # real minimum, no host or application sampler
    data['quiet']=snapshot(pkg)
    data['lock_ms']=float(shell('cat','/proc/uptime').split()[0])*1000
    shell('input','keyevent','KEYCODE_SLEEP')
    time.sleep(10)
    data['end']=snapshot(pkg)
    data['logs']={f:shell('run-as',pkg,'cat','files/'+f) for f in shell('run-as',pkg,'ls','files').split() if re.fullmatch(r'events-\d+',f)}
    (out/f'resource-{run:02}-{m}.json').write_text(json.dumps(data,indent=2))
    print(run,m,flush=True)
    shell('am','force-stop',pkg)  # end this cohort before starting the next
shell('dumpsys','battery','reset')
