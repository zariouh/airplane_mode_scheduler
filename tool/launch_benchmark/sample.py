"""Comparable Android startup samples on one disposable emulator."""
import json
import re
import statistics
import subprocess as sp
import sys
import time
from pathlib import Path

APK, OUTPUT = sys.argv[1:]
PACKAGE = "com.airplane.scheduler"
ACTIVITY = PACKAGE + "/.MainActivity"

def adb(*args):
    return sp.check_output(["adb", *args], text=True, stderr=sp.STDOUT)

def launch(*args):
    result = adb("shell", "am", "start", "-W", "-n", ACTIVITY, *args)
    assert "Status: ok" in result, result
    return dict(re.findall(r"^([A-Za-z]+):\s*(.*?)\r?$", result, re.M))

def markers(expected):
    last = ""
    for _ in range(25):
        last = adb("logcat", "-d", "-s", "LaunchBenchmark:I", "ActivityTaskManager:I")
        values = {k: int(v) for k, v in re.findall(r"LaunchBenchmark:\s+(\w+)=(\d+)", last)}
        if expected in values:
            match = re.search(r"Fully drawn com.airplane.scheduler/[^ ]+ \+((?:\d+s)?\d+ms)", last)
            if match:
                duration = re.fullmatch(r"(?:(\d+)s)?(\d+)ms", match[1])
                values["androidFull"] = int(duration[1] or 0)*1000+int(duration[2])
            return values
        time.sleep(.15)
    raise RuntimeError("Launch marker missing: " + expected + "\n" + last[-2600:])

def p90(values):
    return sorted(values)[(9*len(values)+9)//10-1]

sp.run(["adb", "uninstall", PACKAGE], check=False, stdout=sp.DEVNULL)
adb("install", APK)
try:
    home = ("--activity-new-task",)
    samples = {}
    for scenario in ("fresh", "cold", "warm", "hot"):
        if scenario == "cold":
            adb("shell", "am", "force-stop", PACKAGE)
            launch("--ez", "benchmarkSeed", "true")
            time.sleep(1)
        rows = samples[scenario] = []
        for _ in range(15):
            if scenario == "fresh":
                adb("shell", "pm", "clear", PACKAGE)
            if scenario in ("cold", "fresh"):
                adb("shell", "am", "force-stop", PACKAGE)
            if scenario in ("hot", "warm"):
                adb("shell", "input", "keyevent", "KEYCODE_HOME")
                time.sleep(.25)
                pid = adb("shell", "pidof", PACKAGE).strip()
                assert pid
            adb("logcat", "-c")
            start = launch(*home, *(("--activity-clear-task",) if scenario == "warm" else ()))
            values = markers("androidResume" if scenario == "hot" else "actionable")
            state = start.get("LaunchState", "").upper()
            assert state == ("COLD" if scenario in ("fresh", "cold") else scenario.upper()), start
            if scenario in ("warm", "hot"):
                assert adb("shell", "pidof", PACKAGE).strip() == pid
            rows.append({"ttid": int(start["TotalTime"]), "wait": int(start["WaitTime"]), **values})
        print(scenario, {k: [statistics.median(a), p90(a)] for k in rows[0]
              if (a := [row[k] for row in rows if k in row])}, flush=True)
    Path(OUTPUT).write_text(json.dumps({"samples": samples, "api": adb("shell", "getprop", "ro.build.version.sdk").strip(),
        "abi": adb("shell", "getprop", "ro.product.cpu.abi").strip(), "apkBytes": Path(APK).stat().st_size,
        "memory": adb("shell", "dumpsys", "meminfo", PACKAGE)}, indent=2))
finally:
    adb("uninstall", PACKAGE)
