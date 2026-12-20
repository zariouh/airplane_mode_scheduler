"""A simulated user selects the lab app in stock Settings. No shell role assignment."""
import re
import xml.etree.ElementTree as ET
from trial_voice import *

def select():
    log(sh("am start -W -a android.settings.MANAGE_DEFAULT_APPS_SETTINGS"))
    for _ in range(8):
        time.sleep(1.2)
        if "lab.voice/" in sh("settings get secure voice_interaction_service"):
            inspect()
            return
        data=sh("uiautomator dump /data/local/tmp/chooser.xml >/dev/null && cat /data/local/tmp/chooser.xml")
        if not data.startswith("<"): continue
        nodes=[n for n in ET.fromstring(data).iter("node") if n.get("package") in
               ("com.android.settings","com.google.android.permissioncontroller","com.android.permissioncontroller","android")]
        words=[n.get("text","").lower() for n in nodes]
        log("stock chooser",[w[:65] for w in words if w][:15])
        for label in ("ok","allow","change","disposable assistant experiment","default digital assistant app",
                      "default assistant app","digital assistant app","assist app","assist & voice input"):
            if label not in words: continue
            if label in ("ok","allow","change") and 'assistant' not in str(words): continue
            a,b,x,y=map(int,re.findall(r'\d+',nodes[words.index(label)].get('bounds')))
            log("tap",label)
            sh(f"input tap {(a+x)//2} {(b+y)//2}")
            break
    raise RuntimeError('No verified UI role selection')
def pair():
    boot()
    log(adb("install","--no-incremental",os.environ["LAB_OUT"]+"/probe.apk"))
    sh("appops set --uid lab.voice SCHEDULE_EXACT_ALARM allow")
    assert sample("clean")=="0"
    adb("logcat","-c")
    select()
    sh("input keyevent HOME; locksettings set-disabled false; settings put secure lock_screen_lock_after_timeout 0")
    sh("svc wifi disable; dumpsys battery unplug; cmd power set-mode 1")
    time.sleep(3)
    t=time.monotonic()
    control()
    sh("input keyevent SLEEP")
    log(sh("dumpsys deviceidle force-idle"))
    sleep_until(t+12)
    on=sample("after ON")
    sleep_until(t+25)
    off=sample("after scheduled OFF")
    inspect()
    assert on=="1" and off=="0"
try: pair()
finally: capture()
