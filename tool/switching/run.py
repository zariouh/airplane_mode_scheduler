"""Android alarm trial. No adb root or settings-value injection. Host simulates manual Quick Settings changes only."""
from trial import *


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

def select_assistant():
    log(sh("am start -W -a android.settings.MANAGE_DEFAULT_APPS_SETTINGS"))
    for _ in range(8):
        time.sleep(1.2)
        if "com.airplane.scheduler/" in sh("settings get secure voice_interaction_service"):
            log("Settings selected Go Airplane")
            return
        data=sh("uiautomator dump /data/local/tmp/chooser.xml >/dev/null && cat /data/local/tmp/chooser.xml")
        if not data.startswith("<"): continue
        nodes=[n for n in ET.fromstring(data).iter("node") if n.get("package") in
               ("com.android.settings","com.google.android.permissioncontroller","com.android.permissioncontroller","android")]
        words=[n.get("text","").lower() for n in nodes]
        log("stock chooser",[w[:65] for w in words if w][:15])
        for label in ("ok","allow","change","go airplane","default digital assistant app",
                      "default assistant app","digital assistant app","assist app","assist & voice input"):
            if label not in words: continue
            if label in ("ok","allow","change") and 'assistant' not in str(words): continue
            a,b,x,y=map(int,re.findall(r'\d+',nodes[words.index(label)].get('bounds')))
            log("tap",label)
            sh(f"input tap {(a+x)//2} {(b+y)//2}")
            break
    raise RuntimeError('No verified UI role selection')

def sample_memory(method):
    names = [pkg]
    if method == "nightzuku":
        names += [owner,"shizuku_server"]
    for name in names:
        pid = sh("pidof " + name)
        if pid.isdigit():
            log(method,name,pid,sh(f"dumpsys meminfo {pid} | grep 'TOTAL PSS:'"))
        else:
            log(method,name,"not resident")

def immediate_offline():
    # Keep the screen asleep for the entire pause. Only the app can restore ON.
    sh("svc data disable")
    time.sleep(2)
    data = sh("settings get global mobile_data")
    log("mobile data enabled", data)
    assert data == "0"
    act("immediate")
    act("extended")
    time.sleep(12)
    radio("assistant before pause", 1)
    log("external interruption", sh("cmd connectivity airplane-mode disable"))
    for _ in range(35):
        time.sleep(1)
        xml = sh("run-as "+pkg+" cat shared_prefs/native_scheduler.xml")
        trace = ET.fromstring(xml).findtext("string[@name='boundedDiagnosticTrace']", "")
        if "Automatic ON reserved" in trace and sh("settings get global airplane_mode_on") == "1":
            break
    log("immediate evidence",trace[-5400:])
    assert "detail=immediate lock check" in trace and "commandAuthorized=true" in trace
    assert trace.count("Automatic ON reserved") == 1
    radio("Smart Resume without mobile data", 1)
    time.sleep(6)
    act("end")
    time.sleep(10)
    radio("assistant ended", 0)

def wifi_schedule():
    # Real recurring rule, selected provider and original OFF alarms on a locked AVD.
    # Host simulates manual changes. App must issue both Wi-Fi ONs and the final OFF.
    act("wifiSchedule")
    deadline = int(re.findall(r"wifiDeadline=(\d+)", sh("logcat -d -s GoLab:I"))[-1])
    def check_wifi(label, state):
        status = sh("cmd wifi status | head -1")
        log(label, status)
        assert "Wifi is "+state in status, status
    time.sleep(13)
    radio("Wi-Fi schedule start",1)
    check_wifi("explicit start","enabled")
    sh("svc wifi disable")
    time.sleep(4)
    act("snapshot")
    time.sleep(2)
    check_wifi("manual change respected","disabled")
    log("manual pause",sh("cmd connectivity airplane-mode disable"))
    time.sleep(6)
    radio("paused",0)
    act("snapshot")
    check_wifi("no end action on pause","disabled")
    log("manual external resume",sh("cmd connectivity airplane-mode enable"))
    time.sleep(13)
    radio("external resume",1)
    check_wifi("resume choice","enabled")
    remaining = deadline-int(sh("date +%s"))
    assert 0 < remaining < 110
    time.sleep(remaining+13)
    xml=sh("run-as "+pkg+" cat shared_prefs/native_scheduler.xml")
    trace=ET.fromstring(xml).findtext("string[@name='boundedDiagnosticTrace']", "")
    log("Wi-Fi decisions",[line for line in trace.splitlines() if "Wi-Fi phase=" in line])
    radio("scheduled OFF with Wi-Fi",0)
    check_wifi("explicit end","disabled")
    for phase in ("start/resume","end"):
        events=[line for line in trace.splitlines() if "Wi-Fi phase="+phase in line]
        assert len(events)==(1 if phase=="end" else 2) and all("result=confirmed" in e for e in events),events

def test(method):
    act(method)
    if method=='nightzuku':
        consent()
    else:
        select_assistant()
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
    sample_memory(method)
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
    if method=='assistant':
        immediate_offline()
    if method=="nightzuku":
        wifi_schedule()
    sh('input keyevent WAKEUP; wm dismiss-keyguard')
    if method=='assistant':
        log("simulate role removal",sh('cmd role remove-role-holder --user 0 android.app.role.ASSISTANT '+pkg))
        time.sleep(3)
        act('snapshot')
        assert 'switchingStatus=ready' not in sh('logcat -d -s GoLab:I | tail -1')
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
