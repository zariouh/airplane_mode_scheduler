from trial import *
def lock():
    sh("input keyevent SLEEP")
def manual():
    sh("input keyevent WAKEUP; wm dismiss-keyguard")
    log("open Android settings",sh("am start -W -a android.settings.AIRPLANE_MODE_SETTINGS"))
    xml=sh("uiautomator dump /data/local/tmp/manual.xml >/dev/null && cat /data/local/tmp/manual.xml")
    if xml.startswith("<"):
        for n in ET.fromstring(xml).iter("node"):
            if n.get("package")=="com.android.settings" and n.get("text","").lower()=="airplane mode":
                a,b,x,y=map(int,re.findall(r"\d+",n.get("bounds")))
                if sh("settings get global airplane_mode_on")=="1":
                    log("tap stock airplane row")
                    sh(f"input tap {(x+a)//2} {(y+b)//2}")
                break
    sample("UI result")
    lock()
def main():
    boot()
    log("manager",adb("install",os.environ["LAB_OUT"]+"/manager.apk",timeout=30))
    log("app",adb("install",os.environ["LAB_OUT"]+"/probe.apk"))
    assert sample("initial")=="0"
    sh("appops set --uid "+pkg+" SCHEDULE_EXACT_ALARM allow")
    adb("logcat","-c")
    time.sleep(3)  # let the fresh image finish package setup
    start()
    grant()
    log(sh("locksettings set-disabled false; settings put secure lock_screen_lock_after_timeout 0"))
    sh("input keyevent HOME; svc wifi disable")
    t=time.monotonic()
    host("smart")
    sh("am kill "+pkg)
    lock()
    sleep_until(t+5)
    log("pid before alarm",sh("pidof "+pkg) or "absent")
    sleep_until(t+17)
    assert sample("after initial ON")=="1", "Missing locked ON"
    sh("am kill "+pkg)
    manual()
    sleep_until(t+36)
    sample("after accelerated opportunity")
    sh("am kill "+pkg)
    sleep_until(t+49)
    assert sample("after original OFF")=="0", "Missing OFF"
    trace=adb("logcat","-d","-v","brief","-s","AirProbe:I","*:S")
    assert "entry=content setting=0" in trace and "end=resume target=true" in trace, "No confirmed interruption cycle"
    assert "target=false workerUid=2000 exit=0" in trace
    capture()
    if os.environ.get("API")=="36": return  # Only the missing keyguard sample
    # Second short pair tests an explicit local revocation fence.
    sh("dumpsys battery unplug; cmd power set-mode 1")
    t=time.monotonic()
    host("arm")
    lock()
    sleep_until(t+14)
    if sample("Battery Saver ON")!="1":return
    log("revoke",sh("pm revoke "+pkg+" moe.shizuku.manager.permission.API_V23")[:120])
    sh("cmd power set-mode 0; dumpsys battery reset")
    sleep_until(t+29)
    sample("refusal after revoke")
    manual()
try: main()
finally:
    capture()
    print(sh("dumpsys activity broadcasts | grep 'android.intent.action.AIRPLANE_MODE ' | head -8"))
