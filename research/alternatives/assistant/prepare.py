"""Apply the minimum reboot delta to a disposable copy of the previous voice lab."""
from pathlib import Path
def replace(file,a,b):
    p=Path(file)
    s=p.read_text()
    assert s.count(a)==1
    p.write_text(s.replace(a,b))
replace('Control.java','.putLong("armed",at)', '''.putLong("armed",at)
            .putLong("offAt",System.currentTimeMillis()+17500)
            .putInt("boot",android.provider.Settings.Global.getInt(c.getContentResolver(),"boot_count",-1))''')
replace('Assistant.java','log(this,"ready");','''log(this,"ready");
        // One accelerated isolated obligation. No other user or schedule runs here.
        int prior=prefs(this).getInt("boot",-1);
        int boot=Settings.Global.getInt(getContentResolver(),"boot_count",-1);
        long late=System.currentTimeMillis()-prefs(this).getLong("offAt",0);
        log(this,"boot="+boot+" armedBoot="+prior+" latenessMs="+late);
        if (prior>=0 && boot==prior+1 && late>=0 && late<180000 &&
            prefs(this).getBoolean("owed",false) && state(this)==1 &&
            prefs(this).edit().remove("boot").commit()) {
            log(this,"revalidate overdue OFF on role rebound");
            request(this,false);
            return;
        }''')
replace('trial_voice.py','try: swipe()', '''def restart():
    boot()
    log(adb("install","--no-incremental",os.environ["LAB_OUT"]+"/probe.apk"))
    sh("appops set --uid lab.voice SCHEDULE_EXACT_ALARM allow")
    assert sample("initial")=="0"
    adb("logcat","-c")
    role("add")
    sh("locksettings set-disabled false; settings put secure lock_screen_lock_after_timeout 0; svc wifi disable")
    time.sleep(3)
    control()
    sh("input keyevent SLEEP")
    time.sleep(10)
    assert sample("before reboot")=="1"
    capture()
    log("reboot with no host unlock or restore")
    adb("reboot")
    time.sleep(5)
    adb("wait-for-device",timeout=65)
    for _ in range(55):
        if sh("getprop sys.boot_completed")=="1": break
        time.sleep(1)
    time.sleep(10)
    inspect()
    off=sample("after reboot")
    trace=adb("logcat","-d","-s","VoiceLab:I","*:S")
    assert off=="0" and "revalidate overdue OFF" in trace and "framework event=false" in trace
try: restart()''')
replace('avd.sh','155s','230s')
