from pathlib import Path
import re,subprocess,sys,time
out,apks=map(Path,sys.argv[1:3]);pkg='org.goairplane.control'
def adb(*a):
 r=subprocess.run(['adb',*map(str,a)],capture_output=True,text=True,timeout=60)
 return (r.stdout+r.stderr).strip()
def shell(*a):return adb('shell',*a)
assert 'Success' in adb('install','-g',apks/'control.apk')
for treatment in ['am-kill','force-stop']:
 shell('am','start','-W','-n',pkg+'/org.goairplane.optimal.Probe')
 shell('input','keyevent','KEYCODE_HOME')
 time.sleep(4)
 before=shell('pidof',pkg)
 shell('am','kill' if treatment=='am-kill' else 'force-stop',pkg)
 for _ in range(5):
    if not shell('pidof',pkg):break
    time.sleep(.8)
 after=shell('pidof',pkg)
 shell('logcat','-c')
 shell('am','start','-W','-n',pkg+'/org.goairplane.optimal.LifetimeDiagnostics')
 time.sleep(1)
 (out/(treatment+'.txt')).write_text('before='+before+' after='+after+'\n'+shell('logcat','-d','-s','RESUME_LIFETIME:I')+'\n'+shell('dumpsys','activity','exit-info',pkg))
