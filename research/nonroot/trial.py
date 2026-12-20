"""Disposable CI AVDs only. The host never issues an airplane-mode switch."""
import os, subprocess as sp, sys, time, re
import xml.etree.ElementTree as ET

pkg = "lab.airprobe"
mgr = "moe.shizuku.privileged.api"
origin = time.monotonic()
def log(*args):
    print("%6.2f" % (time.monotonic()-origin), *args, flush=True)
def adb(*cmd, timeout=15):
    r = sp.run(["adb","-s","emulator-5554",*cmd],stdout=sp.PIPE,stderr=sp.STDOUT,
               text=True,timeout=timeout)
    return r.stdout.strip()
def sh(cmd):
    return adb("shell",cmd)
def boot():
    adb("wait-for-device",timeout=45)
    for _ in range(60):
        if sh("getprop sys.boot_completed")=="1" and "found" in sh("service check package") and sh("pm path android").startswith("package:"):
            time.sleep(4)
            break
        time.sleep(1)
    assert sh("getprop ro.kernel.qemu")=="1" and sh("getprop ro.hardware") in ("ranchu","goldfish")
    log(sh("getprop ro.build.fingerprint"),sh("id"),sh("getenforce"))
    assert sh("id -u")=="2000" and sh("getenforce")=="Enforcing"
    sh("settings put system screen_off_timeout 600000; input keyevent WAKEUP; wm dismiss-keyguard")
def host(op, on=False):
    r=sh("am broadcast -n "+pkg+"/.Fixture --es op "+op+" --ez on "+str(on).lower())
    assert "completed" in r, r
def sample(label):
    # Extract only nonpersonal state, never subscriber, location or network identifiers.
    s=sh('settings get global airplane_mode_on; cmd wifi status | head -1; '
         "dumpsys telephony.registry | grep -m1 'mServiceState=' | grep -oE 'm(Voice|Data)RegState=[0-9]+'; "
         "dumpsys connectivity | grep -m1 'Active default network'; settings get global adb_wifi_enabled")
    log(label,"mode/wifi/voice/data/default/adbWifi",s.replace("\n"," "))
    return s.splitlines()[0]
def start():
    path=sh("pm path "+mgr).splitlines()[0].removeprefix("package:").rsplit("/",1)[0]
    assert re.fullmatch(r"/data/app/[a-zA-Z0-9._~/-]+={0,2}/?[a-zA-Z0-9._~=/-]*",path) or re.fullmatch(r"/data/app/[a-zA-Z0-9._~=/+-]+",path)
    starter=path+"/lib/x86_64/libshizuku.so"
    log("ADB bootstrap",sh(starter))
    time.sleep(2)
    assert sh("pidof shizuku_server").isdigit()
def grant():
    sh("input keyevent WAKEUP; wm dismiss-keyguard")
    log(sh("am start -W -n "+pkg+"/.Consent"))
    time.sleep(1)
    for _ in range(3):
        if "permission=0" in adb("logcat","-d","-s","AirProbe:I","*:S"): return
        xml=sh("uiautomator dump /data/local/tmp/consent.xml >/dev/null && cat /data/local/tmp/consent.xml")
        if not xml.startswith("<"): continue
        for node in ET.fromstring(xml).iter("node"):
            if node.get("package")==mgr and node.get("text","").lower()=="allow all the time":
                a,b,c,d = map(int,re.findall(r"\d+",node.get("bounds")))
                log("approve official test dialog")
                sh(f"input tap {(a+c)//2} {(b+d)//2}")
                time.sleep(1)
                return
    raise RuntimeError("No consent dialog")
def resources(label):
    pid=sh("pidof shizuku_server")
    if not pid.isdigit():
        log(label,"no server")
        return
    log(label,"processes",sh("ps -A -o USER,PID,NAME | grep -Ei 'shizuku|airprobe'"))
    log("memKiB",sh(f"dumpsys meminfo {pid} | grep -E 'TOTAL |Native Heap|Dalvik Heap' | head -5"))
    log("stat pid usr sys ticks",sh("awk '{print $1, $14, $15}' /proc/"+pid+"/stat"))
def capture():
    log("app log")
    print(adb("logcat","-d","-v","brief","-s","AirProbe:I","*:S"),flush=True)
    adb("logcat","-c")
def sleep_until(t):
    time.sleep(max(t-time.monotonic(),0))
def cycle(kind):
    log("cycle",kind)
    if sample("before")!="0": return False
    start_time=time.monotonic()
    host("arm")
    log("before kill pid",sh("pidof "+pkg))
    sh("am kill "+pkg)
    if kind=="idle":
        log(sh("dumpsys battery unplug; cmd power set-mode 1"))
    sh("input keyevent SLEEP")
    if kind=="idle": log(sh("dumpsys deviceidle force-idle"))
    sleep_until(start_time+5)
    log("before alarm pid",sh("pidof "+pkg) or "absent")
    sleep_until(start_time+13)
    on=sample("after ON")
    if kind=="idle":
        log(sh("dumpsys deviceidle unforce; cmd power set-mode 0; dumpsys battery reset"))
    if on!="1":
        capture()
        return False
    if kind=="reboot":
        log("reboot while ON")
        adb("reboot")
        time.sleep(4)
        boot()
        resources("after reboot")
        sample("post-reboot")
        host("check")
        host("recover")
        capture()
        return True
    if kind=="loss":
        pid=sh("pidof shizuku_server")
        assert pid.isdigit()
        log("stop only test server",pid,sh("kill -9 "+pid))
    if kind=="manager": log("manager force stop",sh("am force-stop "+mgr))
    if kind=="revoke": log("Android grant revocation",sh("pm revoke "+pkg+" moe.shizuku.manager.permission.API_V23")[:120])
    sh("am kill "+pkg)
    sleep_until(start_time+20)
    log("before OFF pid",sh("pidof "+pkg) or "absent","server",sh("pidof shizuku_server") or "absent")
    sleep_until(start_time+29)
    sample("after OFF")
    capture()
    return True

def main():
    boot()
    log("manager",adb("install",os.environ["LAB_OUT"]+"/manager.apk",timeout=35))
    log("probe",adb("install",os.environ["LAB_OUT"]+"/probe.apk"))
    assert sample("boot")=="0"
    sh("appops set --uid "+pkg+" SCHEDULE_EXACT_ALARM allow")
    adb("logcat","-c")
    host("ordinary",True)
    sample("unprivileged")
    for perm in ["NETWORK_SETTINGS","NETWORK_AIRPLANE_MODE","WRITE_SECURE_SETTINGS"]:
        log(perm,sh(f"pm grant {pkg} android.permission.{perm}")[:225] or "granted")
    host("raw",True)
    time.sleep(2)
    sample("WSS only")
    host("raw")
    sample("WSS cleared")
    capture()
    sh("pm revoke "+pkg+" android.permission.WRITE_SECURE_SETTINGS")
    time.sleep(1)
    start()
    grant()
    capture()
    sh("input keyevent HOME; svc wifi disable")
    resources("quiet begin")
    time.sleep(4)
    resources("quiet end")
    for mode in ("locked","idle","loss","manager","revoke","reboot"):
        if not cycle(mode): break
        if mode in ("manager","loss","reboot","revoke"):
            if not sh("pidof shizuku_server").isdigit() or mode=="manager": start()
            if mode=="revoke": grant()
            host("recover")
            sample("after explicit recovery entry")
            capture()
    resources("end")
if __name__ == "__main__":
    try: main()
    finally:
        log("diagnostics")
        capture()
        print(adb("logcat","-d","-v","brief","-s","AndroidRuntime:E","Shizuku:E","*:S")[-1400:])
