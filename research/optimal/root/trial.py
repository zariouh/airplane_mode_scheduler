"""Bounded read-only experiment on an enforcing, isolated Google userdebug AVD."""
from pathlib import Path
import re
import subprocess
import sys
import time

out, build = map(Path,sys.argv[1:3])
pkg = "org.goairplane.rootlab"
def adb(*args):
    p=subprocess.run(["adb",*map(str,args)],text=True,capture_output=True,timeout=45)
    return (p.stdout+p.stderr).strip()
def shell(*args):
    return adb("shell",*args)
def log():
    return shell("logcat","-d","-s","RESUME_ROOT_LAB:I","IPC:V","AndroidRuntime:E")
def note(msg):
    with (out/"root-host.txt").open("a") as f: print(shell("cat","/proc/uptime").split()[0], msg,file=f)
def await_line(marker,seconds):
    until=time.monotonic()+seconds
    while time.monotonic()<until:
        if marker in log(): return True
        time.sleep(.5)
    return False

assert "Success" in adb("install",build/"root/lab.apk")
identity=shell("cmd","package","list","packages","-U",pkg)
uid=str(int(re.search(r"uid:(\d+)",identity)[1]))
note("getenforce="+shell("getenforce")+" shell su="+shell("su","0","id")+" app su="+shell("run-as",pkg,"su","0","id"))
note("swipe lock enabled="+shell("locksettings","set-disabled","false"))
shell("settings","put","global","stay_on_while_plugged_in","0")
for path in ["app-grant","bound","daemon"]:
    shell("input","keyevent","KEYCODE_WAKEUP")
    shell("wm","dismiss-keyguard")
    shell("am","force-stop",pkg)  # fixture reset, followed by explicit launch
    shell("logcat","-c")
    shell("am","start","-W","-n",pkg+"/.RootLab","--es","mode",path,"--ez","host",str(path!="app-grant").lower())
    proc=None
    if path!="app-grant":
        adb("push",build/"root/assets/main.jar","/data/local/tmp/optimal-official-main.jar")
        shell("chmod","0444","/data/local/tmp/optimal-official-main.jar")
        assert await_line("client_awaiting_host",6),log()
        # Only this immutable, pinned upstream bootstrap and test component can be run.
        cmd=("su 0 /system/bin/timeout 80 /system/bin/env CLASSPATH=/data/local/tmp/optimal-official-main.jar "
             "/system/bin/app_process64 -Xnoimage-dex2oat /system/bin --nice-name=optimal-root-lab "
             "com.topjohnwu.superuser.internal.RootServerMain "
             "'org.goairplane.rootlab/.RootLab$Watch' "+uid+" "+("start" if path=="bound" else "daemon"))
        proc=subprocess.Popen(["adb","shell",cmd],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    connected=await_line("client_connected",10)
    note(path+" connected="+str(connected))
    shell("input","keyevent","KEYCODE_HOME")
    if path=="daemon" and connected:
        old=shell("pidof",pkg)
        note("daemon client pid_before="+old)
        if old.isdigit(): shell("run-as",pkg,"kill","-15",old)
        time.sleep(1)
        note("daemon client pid_after="+shell("pidof",pkg))
    shell("input","keyevent","KEYCODE_SLEEP")
    time.sleep(2)
    def systemstate():
        return [l.strip() for source in ["power","window policy"] for l in shell("dumpsys",source).splitlines()
                if any(k in l for k in ["mWakefulness=","showing=","mKeyguardOccluded=","inputRestricted="])]
    note(path+" first lock state "+str(systemstate())+" daemon_pid="+shell("pidof","optimal-root-lab"))
    seen=await_line("private_ticket_received",17)
    if connected and not seen:
        shell("input","keyevent","KEYCODE_WAKEUP")
        shell("wm","dismiss-keyguard")
        time.sleep(2)
        note(path+" unlocked state "+str(systemstate()))
        shell("input","keyevent","KEYCODE_SLEEP")
        seen=await_line("private_ticket_received",14)
    raw=shell("logcat","-d","-t","3500")
    filtered=[l for l in raw.splitlines() if any(x in l for x in ["optimal-root-lab","keyguard_subscribed","org.goairplane.rootlab","RESUME_ROOT_LAB","avc: denied","Unable to find app for caller"])]
    (out/(path+"-platform.txt")).write_text("\n".join(filtered)+"\n")

    note(path+" private_receiver="+str(seen)+" client_pid="+shell("pidof",pkg))
    (out/("root-"+path+".txt")).write_text(log()+"\n")
    if proc:
        # The disposable host tears down both the helper and the client between cohorts.
        pid=shell("pidof","optimal-root-lab")
        for number in pid.split():
            if number.isdigit(): shell("su","0","kill","-15",number)
        proc.terminate()
        proc.wait(timeout=5)
shell("am","force-stop",pkg)
adb("uninstall",pkg)
note("cleanup enforcing="+shell("getenforce"))
