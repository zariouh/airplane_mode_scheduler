"""Host-only startup and idle-cost calibration. No phone-state signals."""
import json
import os
import re
import subprocess
import time
from pathlib import Path


def run(lab):
    compiler = Path(os.environ['ANDROID_NDK_HOME']) / 'toolchains/llvm/prebuilt/linux-x86_64/bin/x86_64-linux-android35-clang'
    binary = lab.build/'p9-floor'
    subprocess.run([compiler, '-Wall', '-Werror', '-Os', Path(__file__).with_name('floor.c'), '-o', binary],check=True)
    path = '/data/local/tmp/p9-floor'
    lab.adb('push', binary, path)
    lab.sh('chmod 0555', path)
    start = lab.stamp()
    proc = subprocess.Popen(['adb', 'shell', 'su', '0', path], stdout=subprocess.PIPE, text=True)
    line = proc.stdout.readline().strip()
    pid = int(re.search(r'pid=(\d+)',line)[1])
    before = lab.sample(pid)
    time.sleep(17)
    after = lab.sample(pid)
    event = lab.stamp()
    assert lab.pid('p9-floor') == pid
    lab.sh('su 0 kill -USR1',pid)
    result = proc.communicate(timeout=45)[0].strip()
    (lab.out/'native.jsonl').write_text(json.dumps(dict(start=start,ready=line,before=before,
        preEvent=after,event=event,result=result,exit=proc.returncode))+'\n')
