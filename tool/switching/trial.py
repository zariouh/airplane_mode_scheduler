"""Disposable CI AVDs only. Host Quick Settings simulations are identified in run.py."""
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

def sleep_until(t):
    time.sleep(max(t-time.monotonic(),0))
