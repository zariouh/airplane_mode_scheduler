"""Exercise read-only daemon shutdown and invalidation, including explicit user stop."""
from pathlib import Path
import subprocess,time,json,sys,re
out,apks=map(Path,sys.argv[1:3]);pkg='org.goairplane.rootlab'
def adb(*args):
 p=subprocess.run(['adb',*map(str,args)],capture_output=True,text=True,timeout=75)
 return (p.stdout+p.stderr).strip()
def shell(*s):return adb('shell',*s)
def logs():return shell('logcat','-d','-s','RESUME_ROOT_LAB:I','IPC:V','AndroidRuntime:E')
def until(sub,t):
 end=time.monotonic()+t
 while time.monotonic()<end:
    if sub in logs():return True
    time.sleep(.4)
 return False
shell('locksettings','set-disabled','false')
shell('settings','put','global','stay_on_while_plugged_in','0')
adb('push',apks/'root/assets/main.jar','/data/local/tmp/optimal-official-main.jar')
shell('chmod','0444','/data/local/tmp/optimal-official-main.jar')
for case in ['cancel','force-stop','replace','uninstall','user-stop','expiry']:
 assert 'Success' in adb('install','-r',apks/'root/lab.apk')
 shell('am','force-stop',pkg)
 shell('input','keyevent','KEYCODE_WAKEUP');shell('wm','dismiss-keyguard')
 shell('logcat','-c')
 shell('am','start','-W','-n',pkg+'/.RootLab','--ez','host','true','--ez','observeOnly',str(case=='user-stop').lower())
 uid=str(int(re.search(r'uid:(\d+)',shell('cmd','package','list','packages','-U',pkg))[1]))
 assert until('client_awaiting_host',8),logs()
 cmd=("su 0 /system/bin/timeout 99 /system/bin/env CLASSPATH=/data/local/tmp/optimal-official-main.jar "
      "/system/bin/app_process64 -Xnoimage-dex2oat /system/bin --nice-name=optimal-root-lab com.topjohnwu.superuser.internal.RootServerMain "
      "'org.goairplane.rootlab/.RootLab$Watch' "+uid+" daemon")
 proc=subprocess.Popen(['adb','shell',cmd],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
 try:
    assert until('client_connected',12),logs()
    rootpid=str(int(re.search(r'pid=(\d+) uid=0 .*?root_bound',logs())[1]))
    def live():return 'Uid:' in shell('su','0','cat','/proc/'+rootpid+'/status')
    d={'case':case,'rootpid':rootpid,'before':live()}
    shell('input','keyevent','KEYCODE_HOME')
    if case=='cancel':
        d['cmd']=shell('am','start','-W','-n',pkg+'/.CancelAction','--ez','cancel','true')
        assert until('cancel_requested',5),logs()
    elif case=='force-stop':d['cmd']=shell('am','force-stop',pkg)
    elif case=='replace':d['cmd']=adb('install','--no-incremental','-r',apks/'root/lab-v2.apk')
    elif case=='user-stop':d['cmd']=shell('cmd','activity','stop-app',pkg)
    elif case=='uninstall':d['cmd']=adb('uninstall',pkg)
    else:time.sleep(92)
    time.sleep(2)
    d['two_seconds_after_treatment']=live()
    shell('input','keyevent','KEYCODE_SLEEP')
    time.sleep(6)
    d['after_lock']=live()
    d['main_pid_after']=shell('pidof',pkg)
    d['logs']=logs()
    d['exit']=shell('dumpsys','activity','exit-info',pkg)
    (out/(case+'.json')).write_text(json.dumps(d,indent=2))
 finally:
    proc.terminate();proc.wait(timeout=5)
    if 'rootpid' in locals() and 'optimal-root-lab' in shell('su','0','cat','/proc/'+rootpid+'/cmdline'):
        shell('su','0','kill','-15',rootpid)
    adb('uninstall',pkg)
