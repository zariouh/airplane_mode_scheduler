"""Disposable AVD only. Host samples boundaries, the fixture never polls."""
import viewport
import json
import re
import subprocess
import sys
import time
from pathlib import Path

out, apks = map(Path, sys.argv[1:3])
minutes = int(sys.argv[3])
modes = ["control", "standard", "hybrid", "early", "exempt", "retained", "split", "display"]

def adb(*args):
    p = subprocess.run(["adb", *map(str,args)], text=True, capture_output=True, timeout=75)
    return (p.stdout + p.stderr).strip()

def shell(*args):
    return adb("shell", *args)

def stamp():
    return float(shell("cat", "/proc/uptime").split()[0])

def mark(what):
    with (out/"host.tsv").open("a") as f:
        print(stamp(), what, sep="\t", file=f, flush=True)

def snapshot(label):
    rows=[]
    for m in modes:
        pkg="org.goairplane."+m
        for name in [pkg, pkg+":watch"]:
            pid=shell("pidof",name)
            if not pid.isdigit():
                rows.append(dict(name=name,pid=None))
                continue
            raw=shell("run-as",pkg,"cat",f"/proc/{pid}/stat")
            stat=raw.split(") ",1)[-1].split()
            rows.append(dict(name=name,pid=pid,ticks=sum(map(int,stat[11:13])) if len(stat)>13 and stat[11].isdigit() else None,
                             rss_pages=stat[21] if len(stat)>21 else None))
        files=shell("run-as",pkg,"ls","files").split()
        for file in files:
            if re.fullmatch(r"events-\d+",file):
                (out/f"{label}-{m}-{file}.txt").write_text(shell("run-as",pkg,"cat","files/"+file)+"\n")
    (out/f"{label}-process.json").write_text(json.dumps(rows,indent=2))
    procs=shell("dumpsys","activity","processes")
    selected=[line for line in procs.splitlines() if "org.goairplane." in line or "isFrozen=" in line]
    (out/f"{label}-process.txt").write_text("\n".join(selected))
    (out/f"{label}-power.txt").write_text(shell("dumpsys","power"))
    (out/f"{label}-alarms.txt").write_text(shell("dumpsys","alarm"))
    (out/f"{label}-jobs.txt").write_text(shell("dumpsys","jobscheduler"))

def run():
    shell("settings","put","system","screen_off_timeout","14400000")
    shell("settings","put","global","stay_on_while_plugged_in","0")
    shell("locksettings","set-disabled","false")
    shell("wm","dismiss-keyguard")
    shell("cmd","connectivity","airplane-mode","disable")
    (out/"device.txt").write_text("\n".join([shell("getprop","ro.build.fingerprint"),shell("getconf","CLK_TCK"),shell("getenforce"),shell("id"),shell("su","0","id")]))
    viewport.prepare(out)
    for m in modes:
        pkg="org.goairplane."+m
        assert "Success" in adb("install","-g",apks/(m+".apk"))
        if m=="exempt":
            mark(shell("cmd","deviceidle","whitelist","+"+pkg))
        start=shell("am","start","-W","-n",pkg+"/org.goairplane.optimal.Probe",
                    "--el","minMs",str(5000 if minutes==0 else 300000),
                    "--el","windowMs",str((minutes+30)*60000))
        assert "Status: ok" in start, (pkg,start)
    shell("input","keyevent","KEYCODE_HOME")
    mark("background")
    time.sleep(10)
    viewport.awake(out,"launch completed")
    snapshot("start")
    # Leave the screen interactive for the whole wall-clock interval.
    time.sleep(minutes*60 if minutes else 10)
    viewport.awake(out,"before lock")
    snapshot("quiet")
    mark("lock")
    shell("input","keyevent","KEYCODE_SLEEP")
    time.sleep(12)
    viewport.locked(out)
    snapshot("locked")
    for m in modes:
        (out/(m+"-battery.txt")).write_text(shell("dumpsys","batterystats","--charged","org.goairplane."+m))
    mark("end")

try:
    run()
finally:
    shell("cmd","deviceidle","whitelist","-org.goairplane.exempt")
