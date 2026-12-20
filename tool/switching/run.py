"""Android alarm trial. No adb root, host connectivity switch or settings-value injection."""
from trial import *
from pathlib import Path

pkg = 'com.airplane.scheduler'
owner = 'kerneldroid.nightzuku'
def act(op):
    log(op,sh(f'am broadcast -n {pkg}/.Lab --es op {op}'))
    time.sleep(1)
    log(sh('logcat -d -s GoLab:I | tail -2'))
def radio(label, expected):
    actual=sample(label)
    assert actual==str(expected), label
    assert 'locked=true' in sh("dumpsys window policy | grep -iE 'lock|keyguard'").lower() or 'Asleep' in sh('dumpsys power | grep mWakefulness=')
def consent():
    log(sh(f'am start -W -n {pkg}/.LabConsent'))
    for _ in range(4):
        time.sleep(1)
        data=sh('uiautomator dump /data/local/tmp/confirm.xml >/dev/null && cat /data/local/tmp/confirm.xml')
        if not data.startswith('<'): continue
        for n in ET.fromstring(data).iter('node'):
            if n.get('package')==owner and n.get('text','').lower()=='allow all the time':
                a,b,x,y=map(int,re.findall(r'\d+',n.get('bounds')))
                sh(f'input tap {(a+x)//2} {(b+y)//2}')
                time.sleep(3)
                return
    raise RuntimeError('No permission dialog')

def test(method):
    act(method)
    if method=='nightzuku':
        consent()
    else:
        log(sh('cmd role add-role-holder --user 0 android.app.role.ASSISTANT '+pkg))
        time.sleep(4)
    act('snapshot')
    sh('input keyevent HOME; input keyevent SLEEP')
    time.sleep(3)
    sh('am kill '+pkg)
    log('pre-ON',sh('pidof '+pkg))
    t=time.monotonic()
    act('start')
    sleep_until(t+14)
    radio(method+' ON',1)
    act('root')
    assert "Finish the current session" in sh('logcat -d -s GoLab:I | tail -2')
    if method=='nightzuku':
        sh('am kill '+pkg)
        pid=sh('pidof shizuku_server')
        assert pid.isdigit()
        log('fault',pid,sh('kill -9 '+pid))
    sleep_until(t+45)
    log('before OFF',sh("ps -A | grep -E 'shizuku_server|com.airplane.scheduler'"))
    sleep_until(t+72)
    radio(method+' OFF',0)
    act('snapshot')
    assert 'restorationOwned=false' in sh('logcat -d -s GoLab:I | tail -1')
    sh('input keyevent WAKEUP; wm dismiss-keyguard')
def main():
    boot()
    for path in ('manager.apk','stub.apk','build/app/outputs/flutter-apk/app-debug.apk'):
        assert 'Success' in adb('install','--no-incremental',path,timeout=45)
    sh('appops set --uid '+pkg+' SCHEDULE_EXACT_ALARM allow')
    sh('locksettings set-disabled false; settings put secure lock_screen_lock_after_timeout 0; svc wifi disable')
    base=sh('pm path '+owner).splitlines()[0].removeprefix('package:').rsplit('/',1)[0]
    assert re.fullmatch(r'/data/app/[a-zA-Z0-9._~=/+-]+',base)
    log(sh(base+'/lib/x86_64/libshizuku.so'))
    time.sleep(6)
    failed=[]
    for m in ('nightzuku','assistant'):
        try:
            if sample('initial')!='0': raise RuntimeError('Initial state is not OFF')
            test(m)
        except Exception as e:
            import traceback
            traceback.print_exc()
            failed.append(m)
            sh('input keyevent WAKEUP; wm dismiss-keyguard')
    assert not failed,failed
try: main()
finally:
    print(sh("logcat -d -s GoLab:I AndroidRuntime:E ShizukuProvider:I | tail -60"))
    print(sh("run-as "+pkg+" cat shared_prefs/native_scheduler.xml | grep boundedDiagnosticTrace | tail -c 4300"))
