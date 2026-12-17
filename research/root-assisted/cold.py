"""Cold setting job to lock eligibility. One-shot private tokens, no switching."""
import json
import re
import subprocess
import time


def compare(lab):
    pkg, sh, pid, sample = lab.pkg, lab.sh, lab.pid, lab.sample
    for case in ('denied', 'cancel', 'loss', 'idle', 'bound', 'service'):
        real = case in ('bound', 'service')
        control = case in ('service', 'denied')
        exempt = case == 'service'
        lab.wake()
        sh('am force-stop', pkg)
        sh('cmd deviceidle whitelist', ('+' if exempt else '-')+pkg)
        sh('cmd connectivity airplane-mode enable')
        time.sleep(2)
        sh('logcat -c')
        sh('am start -W -n', pkg+'/.RootLab --es mode cold --es arm',
           'service' if control else 'bound', '--ez real',str(real).lower())
        assert lab.until('cold_armed result=1',10)
        time.sleep(1)
        def kill_main():
            main = pid(pkg)
            if main:
                sh('run-as',pkg,'kill -15',main)
                time.sleep(.8)
            return pid(pkg)
        result = dict(case=case, exempt=exempt, preOff=kill_main(), off=lab.stamp())
        sh('cmd connectivity airplane-mode disable')
        if not lab.until('independent_alarm',60):
            result['pending']=True
            (lab.out/(case+'.txt')).write_text(lab.trace())
            with (lab.out/'cold.jsonl').open('a') as f:
                print(json.dumps(result),file=f)
            continue
        proc = None
        if not control and lab.until('await_bootstrap',15):
            result['launch']=lab.stamp()
            cmd = ("su 0 /system/bin/timeout 375 /system/bin/env CLASSPATH="+lab.jar+
                   " /system/bin/app_process64 -Xnoimage-dex2oat /system/bin --nice-name=phase9-probe "
                   "com.topjohnwu.superuser.internal.RootServerMain "
                   "'org.goairplane.rootlab/.RootLab$Watch' "+str(lab.uid)+" start")
            proc=subprocess.Popen(['adb','shell',cmd], stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        if case=='denied':
            lab.until('admission_error',5)
        else:
            lab.until('ready radio=',10)
        result['preLock']=kill_main()
        root=pid('phase9-probe')
        anchor=pid(pkg+':anchor')
        result['start']=[sample(anchor),sample(root)]
        if case=='cancel':
            result['cancel']=lab.stamp()
            sh('am start -W -n',pkg+'/.RootLab --es mode cancel')
            lab.until('invalidated',5)
            time.sleep(1)
        if case=='loss' and root:
            sh('su 0 kill -15',root)
            time.sleep(1)
        result['firstLock']=lab.stamp()
        sh('input keyevent KEYCODE_SLEEP')
        if real:
            time.sleep(3)
            lab.wake()
            min_ms=int(re.search(r'cold_off arm=\w+ min=(\d+)',lab.trace())[1])
            result['quietStart']=[sample(anchor),sample(root)]
            time.sleep(max(0,(min_ms+3500-lab.stamp())/1000))
            result['quietEnd']=[sample(anchor),sample(root)]
            result['eligibleLock']=lab.stamp()
            sh('input keyevent KEYCODE_SLEEP')
            lab.until('accepted=true',12)
        elif case=='cancel':
            time.sleep(18)
        else:
            if case=='idle':
                sh('dumpsys battery unplug')
                result['forced']=sh('cmd deviceidle force-idle')
            lab.until('accepted=true',52)
            if case=='idle':
                result['idle']=sh('cmd deviceidle get deep')
                sh('cmd deviceidle unforce')
                sh('dumpsys battery reset')
        time.sleep(1)
        result['end']=[sample(anchor),sample(root)]
        events=lab.trace()
        (lab.out/(case+'.txt')).write_text(events)
        result['accepted']=events.count('accepted=true')
        result['rootAliveAtEnd']=bool(root and result['end'][1])
        print(result)
        with (lab.out/'cold.jsonl').open('a') as f:
            print(json.dumps(result),file=f)
        sh('am force-stop',pkg)
        if proc:
            proc.wait(timeout=12)
        assert not pid('phase9-probe')
        assert result['accepted']<=1 and (case!='cancel' or result['accepted']==0)
    sh('cmd deviceidle whitelist -'+pkg)
