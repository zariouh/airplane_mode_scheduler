"""Short admission and teardown experiment for disposable Android virtual devices."""
import json
from pathlib import Path
import re
import subprocess
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'optimal'))
import viewport

out, apks = map(Path, sys.argv[1:])
variants = {
    'exactsplit': ('exact', False, 225_000),
    'exactcap': ('exact', False, 20_000),
    'contentsplit': ('content', False, 225_000),
    'contentexempt': ('content', True, 225_000),
}


def adb(*args, check=True):
    result = subprocess.run(['adb', *map(str, args)], text=True, capture_output=True,
                            timeout=45, check=check)
    return (result.stdout + result.stderr).strip()


def shell(*args, check=True):
    return adb('shell', *args, check=check)


def elapsed_ms():
    return round(1000 * float(shell('cat', '/proc/uptime').split()[0]))


def traces(package):
    files = shell('run-as', package, 'ls', 'files', check=False).split()
    return {
        name: shell('run-as', package, 'cat', 'files/' + name)
        for name in files if re.fullmatch(r'events-\d+', name)
    }


def snapshot(stage):
    states = {}
    for mode in variants:
        package = 'org.goairplane.' + mode
        processes = {}
        for suffix in ['', ':watch']:
            pid = shell('pidof', package + suffix, check=False)
            processes[suffix or 'main'] = {
                'pid': int(pid) if pid.isdigit() else None,
                'stat': shell('run-as', package, 'cat', '/proc/' + pid + '/stat', check=False)
                if pid.isdigit() else None,
            }
        states[mode] = {'processes': processes, 'events': traces(package)}
    record = {'at_ms': elapsed_ms(), 'mode': states}
    (out / (stage + '.json')).write_text(json.dumps(record, indent=2) + '\n')
    (out / (stage + '-services.txt')).write_text(shell('dumpsys', 'activity', 'services') + '\n')
    return states


def run():
    shell('settings', 'put', 'system', 'screen_off_timeout', '900000')
    viewport.prepare(out)
    shell('cmd', 'connectivity', 'airplane-mode', 'enable')
    for mode, (source, exempt, timeout) in variants.items():
        package = 'org.goairplane.' + mode
        assert 'Success' in adb('install', '-g', apks / (mode + '.apk'))
        if exempt:
            shell('cmd', 'deviceidle', 'whitelist', '+' + package)
        shell('cmd', 'appops', 'set', package, 'SCHEDULE_EXACT_ALARM', 'allow')
        shell('cmd', 'appops', 'set', '--uid', package, 'SCHEDULE_EXACT_ALARM', 'allow')
        launch = shell('am', 'start', '-W', '-n', package + '/org.goairplane.optimal.StartContext',
                       '--es', 'path', source, '--ez', 'split', 'true', '--el', 'observerMs', timeout)
        assert 'Status: ok' in launch, launch
    shell('input', 'keyevent', 'KEYCODE_HOME')
    time.sleep(28)
    for mode in variants:
        shell('am', 'kill', 'org.goairplane.' + mode)
    time.sleep(2)
    cold = snapshot('before-interruption')
    assert all(not r['processes']['main']['pid'] for r in cold.values()), cold
    interruption = elapsed_ms()
    shell('cmd', 'connectivity', 'airplane-mode', 'disable')
    # Exact alarm is requested for 90s after each enrollment. Leave its own short
    # expiry control time to elapse, without invoking any job or service by hand.
    time.sleep(99)
    admitted = snapshot('after-admission')
    for mode in ('exactsplit', 'contentexempt'):
        package = 'org.goairplane.' + mode
        main = admitted[mode]['processes']['main']['pid']
        if main:
            shell('run-as', package, 'kill', '-9', main)
    before_lock = snapshot('before-lock')
    for mode in ('exactsplit', 'contentexempt'):
        assert not before_lock[mode]['processes']['main']['pid'], before_lock
    viewport.awake(out, 'before measured lock')
    lock = elapsed_ms()
    shell('input', 'keyevent', 'KEYCODE_SLEEP')
    time.sleep(10)
    viewport.locked(out)
    end = elapsed_ms()
    snapshot('locked')
    (out / 'markers.json').write_text(json.dumps(
        {'interruption_ms': interruption, 'lock_ms': lock, 'last_locked_sample_ms': end},
        indent=2) + '\n')
    facilities = {}
    for command in (
        ('service', 'list'),
        ('dumpsys', 'suspend_control_internal', '--suspend_stats'),
        ('dumpsys', 'battery'),
        ('dumpsys', 'batterystats', '--checkin'),
    ):
        facilities[' '.join(command)] = shell(*command, check=False)
    (out / 'facilities.json').write_text(json.dumps(facilities, indent=2) + '\n')


try:
    run()
finally:
    shell('cmd', 'deviceidle', 'whitelist', '-org.goairplane.contentexempt', check=False)
