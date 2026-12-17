"""One genuine 121 minute wait. Disposable AVD control, never a product build."""
import json
import time


def observe(lab):
    pkg, sh, pid = lab.pkg, lab.sh, lab.pid
    def terminate_main():
        p = pid(pkg)
        if p:
            sh('run-as', pkg, 'kill -15', p)
            time.sleep(1)
        return pid(pkg)

    def evidence(stage):
        (lab.out / (stage+'.txt')).write_text(lab.trace()+'\n'+
            sh("dumpsys activity services "+pkg+" | grep -E 'isForeground|ServiceRecord'"))
        print(stage,lab.stamp(),flush=True)

    time.sleep(45)
    lab.wake()
    sh('settings put system screen_off_timeout 9000000')
    sh('cmd deviceidle whitelist +'+pkg)
    sh('cmd connectivity airplane-mode enable')
    time.sleep(2)
    sh('logcat -c')
    sh('am start -W -n',pkg+'/.RootLab --es mode cold --es arm service --ez real true')
    assert lab.until('cold_armed result=1',15)
    time.sleep(2)
    assert not terminate_main()
    off=lab.stamp()
    sh('cmd connectivity airplane-mode disable')
    ok=lab.until('ready radio=',55)
    evidence('start')
    assert ok and not terminate_main()
    observer=pid(pkg+':anchor')
    assert observer
    t=time.monotonic()
    with (lab.out/'samples.jsonl').open('w') as fp:
        for minute in [0,5,15,30,60,90,121]:
            time.sleep(max(0,t+60*minute-time.monotonic()))
            live=pid(pkg+':anchor')
            row=dict(off=off,minute=minute,main=pid(pkg),live=live,
                     observer=lab.sample(live),power=sh('dumpsys power | grep mWakefulness='))
            print(json.dumps(row),file=fp,flush=True)
            evidence('m'+str(minute))
            if live!=observer or 'Awake' not in row['power']:
                (lab.out/'loss.txt').write_text(sh('dumpsys activity exit-info',pkg))
                return
            if minute==15:
                # Remove any main process created by the independent minimum alarm.
                assert not terminate_main()
    event=lab.stamp()
    sh('input keyevent KEYCODE_SLEEP')
    lab.until('accepted=true',12)
    time.sleep(2)
    evidence('end')
    (lab.out/'event.json').write_text(json.dumps(dict(event=event, main=pid(pkg),
        observer=lab.sample(pid(pkg+':anchor')),at=lab.stamp())))
