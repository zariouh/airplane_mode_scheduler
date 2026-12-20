"""Role selection is simulated by the shell on a disposable image only."""
import os, sys, time
sys.path.insert(0,os.path.abspath(".."))
from trial import adb,sh,sample,boot,log,sleep_until
pkg="lab.voice"
def inspect():
    log("role",sh("settings get secure assistant; settings get secure voice_interaction_service"))
    log("process",sh("ps -A -o USER,PID,NAME | grep lab.voice"))
    log("memory KiB",sh("dumpsys meminfo lab.voice | grep 'TOTAL ' | head -3"))
def role(action):
    log(action, sh("cmd role "+action+"-role-holder --user 0 android.app.role.ASSISTANT lab.voice"))
    time.sleep(2)
    inspect()
def capture():
    print(adb("logcat","-d","-v","brief","-s","VoiceLab:I","AndroidRuntime:E","VoiceInteractionManagerService:W","VoiceSettingsActivity:W","*:S")[-3200:])
    adb("logcat","-c")
def control(restore=False):
    log(sh("am broadcast -n lab.voice/.Control --ez recover "+str(restore).lower()))
def main():
    boot()
    log(adb("install",os.environ["LAB_OUT"]+"/probe.apk"))
    sh("appops set --uid lab.voice SCHEDULE_EXACT_ALARM allow")
    assert sample("clean")=="0"
    adb("logcat","-c")
    log("resolver",sh("cmd package resolve-activity --brief -a android.settings.VOICE_CONTROL_AIRPLANE_MODE -c android.intent.category.VOICE"))
    role("add")
    if "lab.voice" not in sh("settings get secure voice_interaction_service"):
        raise RuntimeError("No active eligible assistant")
    sh("svc wifi disable")
    for mode in ("locked","idle","loss","reboot"):
        t=time.monotonic()
        log("scenario",mode)
        control()
        sh("input keyevent SLEEP")
        if mode=="idle":log(sh("dumpsys battery unplug; cmd power set-mode 1; dumpsys deviceidle force-idle"))
        sleep_until(t+10)
        active=sample("after ON")
        if mode=="idle":log(sh("dumpsys deviceidle unforce; cmd power set-mode 0; dumpsys battery reset"))
        if active!="1":
            capture()
            if mode=="locked":break
            continue
        if mode=="loss":role("remove")
        if mode=="reboot":
            capture()
            adb("reboot")
            time.sleep(4)
            boot()
            inspect()
            sample("after reboot")
            control(True)
            time.sleep(3)
            sample("explicit recovery")
            break
        sleep_until(t+21)
        off=sample("after OFF")
        capture()
        if mode=="loss":role("add")
        if off!="0":
            control(True)
            time.sleep(3)
            if sample("explicit recovery")!="0":break
    inspect()
def swipe():
    boot()
    log(adb("install",os.environ["LAB_OUT"]+"/probe.apk"))
    sh("appops set --uid lab.voice SCHEDULE_EXACT_ALARM allow")
    assert sample("clean")=="0"
    adb("logcat","-c")
    role("add")
    log(sh("locksettings set-disabled false; settings put secure lock_screen_lock_after_timeout 0"))
    sh("svc wifi disable; dumpsys battery unplug; cmd power set-mode 1")
    time.sleep(2)
    time.sleep(2)
    control()
    t=time.monotonic()
    sh("input keyevent SLEEP")
    sleep_until(t+10)
    assert sample("keyguard ON")=="1"
    log(sh("am broadcast -n lab.voice/.Control --ez exit true"))
    sleep_until(t+15)
    inspect()
    sleep_until(t+23)
    assert sample("after original OFF")=="0"
    trace=adb("logcat","-d","-v","brief","-s","VoiceLab:I","*:S")
    assert "voice action on=false" in trace and "framework event=false" in trace
    inspect()
    sh("cmd power set-mode 0; dumpsys battery reset")

try: swipe()
finally: capture()
