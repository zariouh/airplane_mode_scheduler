"""Measure thirty actual waiting minutes in the same isolated AVD. The root observer is read-only."""
from pathlib import Path
import subprocess,time,json,sys,re
out,apks=map(Path,sys.argv[1:3]); pkg='org.goairplane.rootlab'
modes=['control','retained','split','gated']
def adb(*args):
 p=subprocess.run(['adb',*map(str,args)],capture_output=True,text=True,timeout=65)
 return (p.stdout+p.stderr).strip()
def shell(*s):return adb('shell',*s)
def logs():return shell('logcat','-d','-s','RESUME_ROOT_LAB:I','IPC:V','AndroidRuntime:E')
def await_marker(key,t):
 until=time.monotonic()+t
 while time.monotonic()<until:
    if key in logs():return True
    time.sleep(.4)
 return False
def capture(name,rootpid):
 result={'elapsed':shell('cat','/proc/uptime'),'boot':shell('getprop','ro.build.fingerprint')}
 for m in ['daemon','root-client','control','gated','retained','split','split:watch']:
    pid=rootpid if m=='daemon' else shell('pidof',pkg if m=='root-client' else 'org.goairplane.'+m)
    row={'pid':pid}
    if pid.isdigit():
        row['stat']=shell('su','0','cat','/proc/'+pid+'/stat')
        row['mem']=shell('su','0','cat','/proc/'+pid+'/smaps_rollup')
    result[m]=row
 for key,args in {'suspend':['dumpsys','suspend_control_internal','--suspend_stats'],'alarms':['dumpsys','alarm'],'power':['dumpsys','power']}.items():
    (out/(name+'-'+key+'.txt')).write_text(shell(*args))
 (out/(name+'.json')).write_text(json.dumps(result,indent=2))
shell('settings','put','system','screen_off_timeout','7200000')
shell('settings','put','global','stay_on_while_plugged_in','0')
shell('locksettings','set-disabled','false')
shell('wm','dismiss-keyguard')
shell('cmd','connectivity','airplane-mode','disable')
shell('dumpsys','battery','unplug')
assert 'Success' in adb('install',apks/'root/lab.apk')
for m in modes:
 assert 'Success' in adb('install','-g',apks/(m+'.apk'))
 assert 'Status: ok' in shell('am','start','-W','-n','org.goairplane.'+m+'/org.goairplane.optimal.Probe','--el','minMs',300000,'--el','windowMs',2400000)
uid=str(int(re.search(r'uid:(\d+)',shell('cmd','package','list','packages','-U',pkg))[1]))
adb('push',apks/'root/assets/main.jar','/data/local/tmp/optimal-official-main.jar')
shell('chmod','0444','/data/local/tmp/optimal-official-main.jar')
shell('logcat','-c')
shell('am','start','-W','-n',pkg+'/.RootLab','--es','mode','daemon','--ez','host','true','--ez','longTrial','true')
assert await_marker('client_awaiting_host',8),logs()
cmd=("su 0 /system/bin/timeout 2165 /system/bin/env CLASSPATH=/data/local/tmp/optimal-official-main.jar "
     "/system/bin/app_process64 -Xnoimage-dex2oat /system/bin --nice-name=optimal-root-lab com.topjohnwu.superuser.internal.RootServerMain "
     "'org.goairplane.rootlab/.RootLab$Watch' "+uid+" daemon")
proc=subprocess.Popen(['adb','shell',cmd],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
rootpid=None
try:
 assert await_marker('client_connected',12),logs()
 rootpid=str(int(re.search(r'pid=(\d+) uid=0 .*?root_bound',logs())[1]))
 shell('input','keyevent','KEYCODE_HOME')
 client=shell('pidof',pkg); assert client.isdigit()
 shell('run-as',pkg,'kill','-15',client);time.sleep(2)
 assert not shell('pidof',pkg)
 capture('start',rootpid)
 time.sleep(30*60)
 capture('quiet',rootpid)
 (out/'lock.txt').write_text(shell('cat','/proc/uptime'))
 shell('input','keyevent','KEYCODE_SLEEP')
 time.sleep(12)
 capture('locked',rootpid)
 (out/'handoff.txt').write_text(logs())
 for m in modes:
    p='org.goairplane.'+m
    (out/(m+'.txt')).write_text('\n'.join(shell('run-as',p,'cat','files/'+f) for f in shell('run-as',p,'ls','files').split() if re.fullmatch(r'events-\d+',f)))
finally:
 if rootpid and proc.poll() is None:
    if 'optimal-root-lab' in shell('su','0','cat','/proc/'+rootpid+'/cmdline'):
        shell('su','0','kill','-15',rootpid)
 proc.terminate();proc.wait(timeout=5)
 adb('uninstall',pkg)
 shell('dumpsys','battery','reset')
