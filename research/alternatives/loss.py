"""Server death under airplane mode. Stock Shizuku client. Disposable AVD only."""
from trial import *
from pathlib import Path

name = os.environ['MANAGER']
owner = dict(night='kerneldroid.nightzuku', shevery='com.hamondev.shevery', next=mgr)[name]
def processes(label):
    log(label,sh("ps -A -o USER,PID,PPID,RSS,NAME | grep -Ei 'shevery|nightzuku|shizuku|airprobe'"))
def approve():
    log(sh("am start -W -n "+pkg+"/.Consent"))
    for _ in range(4):
        time.sleep(1)
        xml=sh("uiautomator dump /data/local/tmp/dialog.xml >/dev/null && cat /data/local/tmp/dialog.xml")
        if not xml.startswith('<'): continue
        nodes=[n for n in ET.fromstring(xml).iter('node') if n.get('package') in (mgr,owner)]
        log('provider UI',[n.get('text','')[:80] for n in nodes if n.get('text')][:14])
        for n in nodes:
            if n.get('text','').lower() in ('always allow','allow all the time'):
                a,b,x,y=map(int,re.findall(r'\d+',n.get('bounds')))
                log('consent through manager')
                sh(f'input tap {(a+x)//2} {(b+y)//2}')
                time.sleep(2)
                return
    raise RuntimeError('No explicit grant')
def one(full):
    pad=5 if os.environ["API"]=="36" else 0
    t=time.monotonic()
    host('arm')
    sh('am kill '+pkg+'; input keyevent SLEEP')
    sleep_until(t+5)
    processes('before ON')
    sleep_until(t+13+pad)
    assert sample('scheduled ON')=='1'
    pid=sh('pidof shizuku_server')
    assert pid.isdigit()
    sh('am kill '+pkg)
    if full:
        # Only the direct native parent of this test server may be faulted.
        parent=sh("awk '{print $4}' /proc/"+pid+"/stat")
        assert parent.isdigit() and int(parent)>1
        exe=sh('readlink /proc/'+parent+'/exe')
        log('parent',parent,exe)
        assert exe.endswith('/libshizuku.so') and owner in exe
        sh('kill -9 '+parent)
        sh('am kill '+owner)
    log('inject loss',pid,sh('kill -9 '+pid))
    sleep_until(t+22+pad)
    processes('before OFF')
    sleep_until(t+31+pad)
    processes('after OFF')
    result=sample('original OFF')
    capture()
    return result
def main():
    boot()
    log(name)
    for f in ['manager.apk','stub.apk',os.environ['LAB_OUT']+'/probe.apk']:
        if Path(f).exists():
            r=adb('install','--no-incremental',f,timeout=35)
            log(f,r)
            assert 'Success' in r
    assert sample('initial')=='0'
    sh('appops set --uid '+pkg+' SCHEDULE_EXACT_ALARM allow')
    adb('logcat','-c')
    path=sh('pm path '+owner).splitlines()[0].removeprefix('package:').rsplit('/',1)[0]
    assert re.fullmatch(r"/data/app/[a-zA-Z0-9._~=/+-]+",path)
    log('bootstrap',sh(path+'/lib/x86_64/libshizuku.so')[:650])
    time.sleep(5)
    processes('startup')
    assert sh('pidof shizuku_server').isdigit()
    approve()
    sh('input keyevent HOME; svc wifi disable; settings put global adb_wifi_enabled 0')
    sh('locksettings set-disabled false; settings put secure lock_screen_lock_after_timeout 0')
    resources('first')
    time.sleep(4)
    resources('second')
    if one(False)=='1':
        # Sample delayed availability, never bootstrap again.
        time.sleep(4)
        processes('late')
        host('recover')
        time.sleep(6)
        sample('explicit recovery entry')
    elif name!='next':
        log('second pair, native parent loss')
        one(True)
try:
    main()
finally:
    capture()
    processes('end')
    print(sh("logcat -b crash -d | grep -E 'Process:|Exception|FATAL' | head -14"))
