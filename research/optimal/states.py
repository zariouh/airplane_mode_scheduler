"""Repeat matched state experiments. Package resets are setup, never the ordinary-death treatment."""
from pathlib import Path
import json, random, re, subprocess, sys, time

out, apks=map(Path,sys.argv[1:3])
modes=['early','exempt','retained','split','display']
def adb(*args, timeout=70):
    r=subprocess.run(['adb',*map(str,args)],text=True,capture_output=True,timeout=timeout)
    return (r.stdout+r.stderr).strip()
def shell(*args): return adb('shell',*args)
def mark(label,detail=''):
    v=float(shell('cat','/proc/uptime').split()[0])
    with (out/'state-host.tsv').open('a') as f:print(v,label,detail,sep='\t',file=f)
    return round(v*1000)
def state(pkg):
    return {s:shell('pidof',pkg+s) for s in ['',':watch']}
def power():
    return '\n'.join(l for l in shell('dumpsys','power').splitlines() if any(k in l for k in ['mWakefulness=','mLowPowerModeEnabled=','mIsPowered=','mDeviceIdleMode=','mLightDeviceIdleMode=']))
def trace(pkg):
    return {n:shell('run-as',pkg,'cat','files/'+n) for n in shell('run-as',pkg,'ls','files').split() if re.fullmatch('events-\d+',n)}
def wake():
    shell('input','keyevent','KEYCODE_WAKEUP')
    shell('wm','dismiss-keyguard')
def clear():
    shell('cmd','deviceidle','unforce')
    shell('cmd','power','set-mode','0')
    wake()
    for m in modes:
        assert 'Success' in shell('pm','clear','org.goairplane.'+m)
def lock(name):
    stamp=mark(name,'lock')
    shell('input','keyevent','KEYCODE_SLEEP')
    return stamp

for m in modes: assert 'Success' in adb('install','-g',apks/(m+'.apk'))
shell('settings','put','system','screen_off_timeout','1800000')
shell('settings','put','global','stay_on_while_plugged_in','0')
shell('locksettings','set-disabled','false')
shell('cmd','connectivity','airplane-mode','disable')
shell('dumpsys','battery','unplug')
api=int(shell('getprop','ro.build.version.sdk'))
randomizer=random.Random(720+api)
scenarios=['ordinary','main-loss','short-session','ordinary','prelock','main-loss','saver','restricted','ordinary','main-loss','deep','light','user-stop','package-update','reboot']
for i,scenario in enumerate(scenarios):
    clear()
    shell('cmd','deviceidle','whitelist','+org.goairplane.exempt')
    if scenario=='saver': shell('cmd','power','set-mode','1')
    name=f'{i:02}-{scenario}'
    moment=mark(name,'begin')
    data={'case':scenario,'api':api,'modes':{},'mark':moment}
    chosen=modes.copy()
    randomizer.shuffle(chosen)
    min_ms=50000 if scenario in ['deep','light','prelock'] else 1800
    for m in chosen:
        pkg='org.goairplane.'+m
        start=shell('am','start','-W','-n',pkg+'/org.goairplane.optimal.Probe','--el','minMs',min_ms,'--el','windowMs',220000 if scenario=='short-session' else 720000)
        assert 'Status: ok' in start,(pkg,start)
        data['modes'][m]={'armed':state(pkg)}
    shell('input','keyevent','KEYCODE_HOME')
    time.sleep(3)
    if scenario=='main-loss':
        for m in chosen:
            pkg='org.goairplane.'+m
            data['modes'][m]['am_kill']=shell('am','kill',pkg)
        time.sleep(1)
        for m in chosen:
            pkg='org.goairplane.'+m
            d=data['modes'][m]
            d['after_am_kill']=state(pkg)
            # Deliberately terminate only the fixture's main PID. Preserve its uid's
            # separate service if Android allows; verify actual outcome independently.
            pid=d['after_am_kill']['']
            if pid.isdigit(): d['sigterm']=shell('run-as',pkg,'kill','-15',pid)
        time.sleep(2)
    if scenario=='restricted':
        for m in chosen:
            pkg='org.goairplane.'+m
            shell('am','set-standby-bucket',pkg,'restricted')
            data['modes'][m]['standby']=shell('am','get-standby-bucket',pkg)
    if scenario=='user-stop':
        for m in chosen: shell('am','force-stop','org.goairplane.'+m)
    if scenario=='package-update':
        for m in chosen: data['modes'][m]['replace']=adb('install','-r',apks/(m+'.apk'))
    if scenario=='reboot':
        adb('reboot'); adb('wait-for-device',timeout=125)
        end=time.monotonic()+90
        while shell('getprop','sys.boot_completed')!='1' and time.monotonic()<end:time.sleep(2)
        wake()
    data['power_before']=power()
    for m in chosen: data['modes'][m]['before_lock']=state('org.goairplane.'+m)
    data['lock_ms']=lock(name)
    if scenario in ['light','deep']:
        data['forced_idle']=shell('cmd','deviceidle','force-idle',scenario)
        data['idle_state']=shell('cmd','deviceidle','get',scenario)
    time.sleep(76 if scenario in ['light','deep','prelock'] else 12)
    data['end_ms']=mark(name,'end')
    data['power_after']=power()
    for m in chosen:
        pkg='org.goairplane.'+m
        data['modes'][m].update(after=state(pkg),logs=trace(pkg))
    (out/(name+'.json')).write_text(json.dumps(data,indent=2))
    print(name, data['end_ms']-data['lock_ms'],flush=True)
shell('cmd','deviceidle','whitelist','-org.goairplane.exempt')
shell('cmd','deviceidle','unforce')
shell('cmd','power','set-mode','0')
shell('dumpsys','battery','reset')
