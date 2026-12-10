from pathlib import Path
import json,re,subprocess,sys,time
out,apks=map(Path,sys.argv[1:3]); variants=[p+str(i) for p in ['inexact','exact','content'] for i in [0,1]]
def adb(*args):
 p=subprocess.run(['adb',*map(str,args)],text=True,capture_output=True,timeout=60)
 return (p.stdout+p.stderr).strip()
def shell(*s):return adb('shell',*s)
shell('settings','put','system','screen_off_timeout','900000')
shell('settings','put','global','stay_on_while_plugged_in','0')
shell('locksettings','set-disabled','false')
shell('cmd','connectivity','airplane-mode','enable')
for v in variants:
 pkg='org.goairplane.'+v; assert 'Success' in adb('install','-g',apks/(v+'.apk'))
 if v[-1]=='1':shell('cmd','deviceidle','whitelist','+'+pkg)
 shell('cmd','appops','set','--uid',pkg,'SCHEDULE_EXACT_ALARM','allow')
 shell('cmd','appops','set',pkg,'SCHEDULE_EXACT_ALARM','allow')
 assert 'Status: ok' in shell('am','start','-W','-n',pkg+'/org.goairplane.optimal.StartContext','--es','path',v[:-1])
shell('input','keyevent','KEYCODE_HOME')
time.sleep(50)
for v in variants:shell('am','kill','org.goairplane.'+v)
time.sleep(2)
(out/'pids-before.txt').write_text('\n'.join(v+' '+shell('pidof','org.goairplane.'+v) for v in variants))
shell('cmd','connectivity','airplane-mode','disable')
time.sleep(125)
(out/'services.txt').write_text(shell('dumpsys','activity','services'))
shell('input','keyevent','KEYCODE_SLEEP');time.sleep(12)
for v in variants:
 pkg='org.goairplane.'+v
 logs=[shell('run-as',pkg,'cat','files/'+f) for f in shell('run-as',pkg,'ls','files').split() if re.fullmatch(r'events-\d+',f)]
 (out/(v+'.txt')).write_text('\n'.join(logs)+'\n')
 if v[-1]=='1':shell('cmd','deviceidle','whitelist','-'+pkg)
