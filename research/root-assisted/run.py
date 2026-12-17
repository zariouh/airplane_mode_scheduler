"""Disposable emulator host. The app never receives an execution command or writes settings."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time

out, build = map(Path, sys.argv[1:])
pkg = 'org.goairplane.rootlab'


def adb(*args):
    p = subprocess.run(['adb', *map(str, args)], text=True, capture_output=True, timeout=50)
    return (p.stdout+p.stderr).strip()


def sh(*args):
    return adb('shell', *args)


def stamp():
    return round(float(sh('cat', '/proc/uptime').split()[0])*1000)


def trace():
    return sh('logcat', '-d', '-s', 'PHASE9:I', 'AndroidRuntime:E', 'IPC:V')


def until(word, seconds):
    end = time.monotonic()+seconds
    while time.monotonic() < end:
        if word in trace():
            return True
        time.sleep(.4)
    return False


def pid(name):
    value = sh('pidof', name)
    return int(value) if value.isdigit() else None


def sample(process):
    if not process:
        return None
    stat = sh('su', '0', 'cat', '/proc/%d/stat' % process).split(') ')[-1].split()
    if len(stat) < 20:
        return None
    pss = sh('su', '0', 'cat', '/proc/%d/smaps_rollup' % process)
    match = re.search(r'^Pss:\s+(\d+)', pss, re.M)
    return dict(pid=process, ms=stamp(), ticks=int(stat[11])+int(stat[12]),
                pssKiB=int(match[1]) if match else None, state=stat[0])


def wake():
    sh('input keyevent KEYCODE_WAKEUP')
    sh('wm dismiss-keyguard')
    time.sleep(.8)


assert sh('getprop ro.kernel.qemu') == '1'
assert sh('getenforce') == 'Enforcing'
assert 'Success' in adb('install', build/'lab.apk')
uid = int(re.search(r'uid:(\d+)', sh('cmd package list packages -U', pkg))[1])
jar = '/data/local/tmp/phase9-official-main.jar'
adb('push', build/'assets/main.jar', jar)
sh('chmod 0444', jar)
sh('locksettings set-disabled false')
sh('settings put system screen_off_timeout 600000')
sh('appops set --uid', pkg, 'SCHEDULE_EXACT_ALARM allow')
(out/'environment.txt').write_text('\n'.join([sh('getprop ro.build.fingerprint'), sh('getenforce'),
    sh('su 0 id'), sh('run-as', pkg, 'su 0 id'), sh('getconf CLK_TCK'), sh('dumpsys power | grep -i "suspend stats"')]))

# Each run launches one non-daemon bootstrap at most. The lab host applies an
# independent timeout and captures only this app's markers. No helper restarts.
def bootstrap(limit):
    cmd = ("su 0 /system/bin/timeout "+str(limit)+" /system/bin/env CLASSPATH="+jar+
           " /system/bin/app_process64 -Xnoimage-dex2oat /system/bin --nice-name=phase9-probe "
           "com.topjohnwu.superuser.internal.RootServerMain "
           "'org.goairplane.rootlab/.RootLab$Watch' "+str(uid)+" start")
    return subprocess.Popen(['adb','shell',cmd],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)


def trial(name):
    mode, case, *_ = name.split('-')
    radio = case in ['off','radio']
    extended = case == 'extended'
    early = case in ['early','idle']
    sh('am force-stop', pkg)
    wake()
    sh('cmd connectivity airplane-mode', 'enable' if radio else 'disable')
    time.sleep(.65)
    sh('logcat -c')
    result = {'name':name, 'start':stamp()}
    if extended:
        sh('settings put system screen_off_timeout 6000000')
    launch = sh('am start -W -n', pkg+'/.RootLab', '--es mode', mode,
                '--ez radio', str(radio).lower(), '--ez early', str(early).lower(), '--ez extended', str(extended).lower(),
                '--ez broadcast',str(case=='radio').lower())
    proc = None
    if mode == 'bound' and until('await_bootstrap', 65 if extended else 20):
        result['bootstrap'] = stamp()
        limit = 5850 if extended else 72
        proc = bootstrap(limit)
    result['ready'] = until('alarm_registered' if early else 'ready radio=', 40 if extended else 14)
    main = pid(pkg)
    result['originalMain'] = main
    if main:
        sh('run-as', pkg, 'kill -15', main)
    time.sleep(.75)
    result['mainBefore'] = pid(pkg)
    anchor = pid(pkg+':anchor')
    root = pid('phase9-probe')
    result['before'] = [sample(anchor), sample(root)]
    if extended:
        (out/"extended-start.txt").write_text(launch+"\n"+trace())
        assert result['ready'] and root and anchor and not result['mainBefore'], result
        # Wall-time test, no host keepalive, polling, app alarms or wake locks.
        print("start long interval",result)
        time.sleep(91*60)
    if case == 'frozen' and anchor:
        result['freeze'] = sh('am freeze --sticky',anchor)
        time.sleep(2)
        result['frozen'] = sh("dumpsys activity processes | grep -E 'Frozen processes|frozen=true|org.goairplane.rootlab' | head -30")
    if case in ['quiet','frozen']:
        time.sleep(17)
    if case == 'saver':
        sh('dumpsys battery unplug')
        sh('cmd power set-mode 1')
        result['saver'] = sh('settings get global low_power')
    if case == 'stop':
        result['stopAt'] = stamp()
        sh('cmd activity stop-app', pkg)
        time.sleep(2)
    if case == 'force':
        result['stopAt'] = stamp()
        sh('am force-stop', pkg)
        time.sleep(2)
    if case == 'loss' and root:
        sh('su 0 kill -15', root)
        time.sleep(1)
    if case == 'kill' and anchor:
        sh('run-as',pkg,'kill -15',anchor)
        time.sleep(2)
    if case == 'update':
        result['install'] = adb('install','-r',build/'lab.apk')
        time.sleep(2)
    if case in ['extended','quiet','lock','saver']:
        result['frozen'] = sh("dumpsys activity processes | grep -E 'Frozen processes|frozen=true|org.goairplane.rootlab' | head -24")
    result['preEvent'] = [sample(anchor),sample(root)]
    if case=='expire':
        time.sleep(66)
    elif case in ['stop','force','loss','kill','update']:
        # No post-stop evaluation, even if a process is still present.
        time.sleep(1)
    elif result['ready']:
        result['event'] = stamp()
        if radio:
            sh('cmd connectivity airplane-mode disable')
            until('job_delivery', 10)
        else:
            sh('input keyevent KEYCODE_SLEEP')
            if case=='idle':
                sh('dumpsys battery unplug')
                result['idle'] = sh('cmd deviceidle force-idle')
            until('receipt', 35 if early else 7)
        time.sleep(.8)
    result['after'] = [sample(anchor),sample(root)]
    result['mainAfter'] = pid(pkg)
    events = trace()
    if case=='frozen' and anchor and pid(pkg+':anchor') == anchor:
        result['thaw'] = sh('am unfreeze',anchor)
    if case=='idle':
        result['idleState'] = sh('cmd deviceidle get deep')
    if extended:
        result["span"] = result["event"] - result["before"][1]["ms"]
    (out/(name+'.txt')).write_text(launch+'\n'+events)
    for key,pattern in [('readyAt','ready radio='), ('sent','sent'), ('received','receipt'),
                        ('job','job_delivery'),('closed','closed'),('destroyed','destroyed')]:
        row = next((x for x in events.splitlines() if 'PHASE9' in x and pattern in x), '')
        match = re.search(r'(\d+) up=',row)
        if match:
            result[key] = int(match[1])
    result['accepted'] = 'accepted=true' in events
    print(json.dumps(result))
    with (out/'records.jsonl').open('a') as stream:
        print(json.dumps(result),file=stream)
    if case in ['idle','saver']:
        sh('cmd deviceidle unforce')
        sh('cmd power set-mode 0')
        sh('dumpsys battery reset')
    sh('am force-stop',pkg)
    if proc:
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            if root and pid('phase9-probe') == root:
                sh('su 0 kill -15',root)
            proc.wait(timeout=75)
    assert not pid('phase9-probe')


wake()
sh('am start -W -n',pkg+'/.RootLab --es mode none')
time.sleep(6)
sh('am force-stop',pkg)
if os.getenv('LONG_WAIT') == 'deadline':
    import deadline
    deadline.run(sys.modules[__name__])
elif os.getenv('LONG_WAIT') == 'cycles':
    import cycles
    cycles.run(sys.modules[__name__])
elif os.getenv('LONG_WAIT') == 'compare':
    import floor_probe
    from cold import compare
    time.sleep(45)
    trial('bound-frozen')
    trial('public-frozen')
    compare(sys.modules[__name__])
    floor_probe.run(sys.modules[__name__])
elif os.getenv('LONG_WAIT') == 'cold':
    from cold import compare
    compare(sys.modules[__name__])
elif os.getenv('LONG_WAIT') == 'yes':
    time.sleep(55)  # let a freshly booted AVD finish its system setup
    trial("bound-extended")
else:
    for scenario in ('service-lock bound-lock bound-radio bound-off service-quiet bound-quiet '
                     'service-lock-2 bound-lock-2 service-saver bound-saver bound-expire '
                     'exact-idle inexact-idle').split():
        trial(scenario)
