"""Verify the device-side lock trajectory independently of the fixture packages."""
import os
import re
import subprocess
import time

def shell(*args):
    return subprocess.check_output(["adb","shell",*args],text=True,timeout=20).strip()

def state():
    power=shell("dumpsys","power")
    policy=shell("dumpsys","window","policy")
    awake=re.search(r"^\s*mWakefulness=(\w+)",power,re.M)
    show=re.search(r"^\s*showing=(true|false)\s*$",policy,re.M)
    return (awake[1] if awake else None,show[1] if show else None)

def expect(awake, showing, out,stage):
    deadline=time.monotonic()+20
    while True:
        v=state()
        if v[0] in awake and v[1]==showing:break
        if time.monotonic()>deadline: raise RuntimeError(f"{stage} expected {awake},{showing}; observed {v}")
        time.sleep(.4)
    with (out/"viewport.tsv").open("a") as f:print(shell("cat","/proc/uptime").split()[0],stage,*v,sep="\t",file=f)

def prepare(out):
    if not os.getenv("VERIFY_VIEWPORT"):return
    shell("svc","power","stayon","true")
    shell("locksettings","set-disabled","false")
    shell("settings","put","secure","lock_screen_lock_after_timeout","0")
    def unlock():
        # Android can display keyguard after the power transition has completed.
        # Interact only before arming any package, never during observation.
        for _ in range(12):
            if state()==("Awake","false"): return
            shell("input","keyevent","KEYCODE_WAKEUP")
            if state()[0]=="Awake":
                shell("wm","dismiss-keyguard")
                shell("input","swipe","500","1750","500","350","280")
                shell("input","keyevent","KEYCODE_HOME")
            time.sleep(.6)
        expect({"Awake"},"false",out,"interactive launcher")
    for attempt in range(3):
        unlock()
        expect({"Awake"},"false",out,"awake calibration")
        shell("input","keyevent","KEYCODE_SLEEP")
        try:
            expect({"Asleep","Dozing"},"true",out,"lock calibration")
            break
        except RuntimeError:
            if attempt==2: raise
    unlock()
    expect({"Awake"},"false",out,"before arming")

def awake(out,stage):
    if os.getenv("VERIFY_VIEWPORT"): expect({"Awake"},"false",out,stage)

def locked(out):
    if os.getenv("VERIFY_VIEWPORT"): expect({"Asleep","Dozing"},"true",out,"measured lock")
