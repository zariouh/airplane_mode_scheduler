"""Three consecutive eligible locks without resetting the app, rapid reversal and reboot.
The lab exercises event delivery, not the production scheduler or its attempt budget.
"""
import json
import subprocess
import time


def run(lab):
    sh, pkg, pid = lab.sh, lab.pkg, lab.pid
    time.sleep(35)
    sh('cmd connectivity airplane-mode disable')
    for variant in ('service', 'bound'):
        lab.wake()
        sh('am force-stop',pkg)
        sh('dumpsys batterystats --reset')
        for code in ['one','two','three','rapid'] + (['reboot'] if variant=='bound' else []):
            lab.wake()
            sh('logcat -c')
            row={'name':variant+'-'+code,'start':lab.stamp()}
            assert pid('phase9-probe') is None
            sh('am start -W -n',pkg+'/.RootLab --es mode',variant)
            proc=None
            if variant=='bound' and lab.until('await_bootstrap',35):
                row['bootstrap']=lab.stamp()
                proc=lab.bootstrap(72)
            row['ready']=lab.until('ready radio=',15)
            main=pid(pkg)
            if main:
                sh('run-as',pkg,'kill -15',main)
            time.sleep(.7)
            row['mainBefore']=pid(pkg)
            row['before']=[lab.sample(pid(pkg+':anchor')),lab.sample(pid('phase9-probe'))]
            if code=='reboot':
                row['bootBefore']=sh('settings get global boot_count')
                (lab.out/(row['name']+'.txt')).write_text(lab.trace())
                lab.adb('reboot')
                time.sleep(10)
                lab.adb('wait-for-device')
                for _ in range(60):
                    if sh('getprop sys.boot_completed')=='1':
                        break
                    time.sleep(2)
                row['bootAfter']=sh('settings get global boot_count')
            else:
                if row['ready']:
                    row['event']=lab.stamp()
                    if code=='rapid':
                        sh('input keyevent KEYCODE_SLEEP; input keyevent KEYCODE_WAKEUP; wm dismiss-keyguard')
                        time.sleep(3)
                    else:
                        sh('input keyevent KEYCODE_SLEEP')
                        lab.until('receipt',9)
                    time.sleep(1)
                events=lab.trace()
                (lab.out/(row['name']+'.txt')).write_text(events)
                row['accepted']=events.count('accepted=true')
                if code=='rapid':
                    sh('am force-stop',pkg)
                    time.sleep(2)
                if code=='three':
                    # Package-specific report only. UID 0 cannot be attributed to this package.
                    report=sh('dumpsys batterystats',pkg)
                    (lab.out/(variant+'-stats.txt')).write_text('\n'.join(
                        x for x in report.splitlines() if 'wake lock' in x.lower() or pkg in x or
                        'wakeups' in x.lower() or 'power model' in x.lower()))
            row['after']=[lab.sample(pid(pkg+':anchor')),lab.sample(pid('phase9-probe'))]
            with (lab.out/'cycles.jsonl').open('a') as f:
                print(json.dumps(row),file=f)
            if proc:
                proc.wait(timeout=74)
            assert not pid('phase9-probe')
