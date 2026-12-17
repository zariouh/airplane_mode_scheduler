"""Separate diagnostics for actual freezer state, cancellation and minimum expiry."""
import json
import re
import time


def freezer(lab, pid):
    if not pid:
        return {}
    group = lab.sh('su 0 cat /proc/%d/cgroup' % pid)
    match = re.search(r'^0::(/[a-zA-Z0-9_/-]+)$',group,re.M)
    if not match:
        return {'group':group}
    path = '/sys/fs/cgroup'+match[1]+'/cgroup.events'
    return {'group':group, 'events':lab.sh('su 0 cat',path)}


def run(lab):
    sh, pkg, pid=lab.sh,lab.pkg,lab.pid
    time.sleep(38)
    sh('cmd connectivity airplane-mode disable')
    alarms=['exact','inexact'] if sh('getprop ro.build.version.sdk')=='36' else ['inexact','exact']
    for case in ['freeze-lock','freeze-cancel'] + alarms:
        lab.wake()
        sh('am force-stop',pkg)
        sh('logcat -c')
        bound=case.startswith('freeze')
        row={'name':case, 'start':lab.stamp()}
        sh('am start -W -n',pkg+'/.RootLab --es mode',
           'bound --ez identified true' if bound else case+' --ez early true --ez real true')
        proc=None
        if bound and lab.until('await_bootstrap',35):
            proc=lab.bootstrap(72)
        row['ready']=lab.until('ready radio=' if bound else 'alarm_registered',18)
        main=pid(pkg)
        if main:
            sh('run-as',pkg,'kill -15',main)
        time.sleep(1)
        row['mainBefore']=pid(pkg)
        anchor=pid(pkg+':anchor')
        if bound and row['ready'] and anchor:
            row['freeze']=sh('am freeze --sticky',anchor)
            time.sleep(4)
            row['client']=freezer(lab,anchor)
            row['helper']=freezer(lab,pid('phase9-probe'))
            row['event']=lab.stamp()
            if case.endswith('lock'):
                sh('input keyevent KEYCODE_SLEEP')
                lab.until('receipt',10)
            else:
                sh('am start -W -n',pkg+'/.RootLab --es mode cancel')
                lab.until('invalidated',8)
                time.sleep(2)
                row['whileCancelled']=pid('phase9-probe')
                row['afterCancel']=freezer(lab,anchor)
                sh('input keyevent KEYCODE_SLEEP')
                time.sleep(4)
            if pid(pkg+':anchor')==anchor:
                row['thaw']=sh('am unfreeze',anchor)
        elif not bound and row['ready']:
            row['event']=lab.stamp()
            sh('input keyevent KEYCODE_SLEEP')
            sh('dumpsys battery unplug')
            row['forced']=sh('cmd deviceidle force-idle')
            row['initialIdle']=sh('cmd deviceidle get deep')
            time.sleep(294)
            lab.until('receipt',75)
            row['finalIdle']=sh('cmd deviceidle get deep')
            sh('cmd deviceidle unforce')
            sh('dumpsys battery reset')
        time.sleep(1)
        row['rootAfter']=pid('phase9-probe')
        trace=lab.trace()
        row['accepted']=trace.count('accepted=true')
        (lab.out/(case+'.txt')).write_text(trace)
        with (lab.out/'deadline.jsonl').open('a') as stream:
            print(json.dumps(row),file=stream)
        sh('am force-stop',pkg)
        if proc:
            proc.wait(timeout=74)
        assert not pid('phase9-probe')
        if case=='freeze-cancel':
            assert row['accepted']==0
