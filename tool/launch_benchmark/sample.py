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
    result = sp.run(["adb", *args], text=True, stdout=sp.PIPE, stderr=sp.STDOUT)
    if result.returncode:
        raise RuntimeError(f"adb {args}: {result.stdout}")
    return result.stdout

def launch(*args):
    result = adb("shell", "am", "start", "-W", "-n", ACTIVITY, *args)
    assert "Status: ok" in result, result
    return dict(re.findall(r"^([A-Za-z]+):\s*(.*?)\r?$", result, re.M))

def markers(expected):
    last = ""
    for _ in range(25):
        last = adb("logcat", "-d", "-s", "LaunchBenchmark:I", "ActivityTaskManager:I")
        values = {k: int(v) for k, v in re.findall(r"LaunchBenchmark:\s+(\w+)=(\d+)", last)}
        if expected in values and (expected == "androidResume" or "dartSnapshot" in values):
            match = re.search(r"Fully drawn com.airplane.scheduler/[^ ]+ \+((?:\d+s)?\d+ms)", last)
            if match:
                duration = re.fullmatch(r"(?:(\d+)s)?(\d+)ms", match[1])
                values["androidFull"] = int(duration[1] or 0)*1000+int(duration[2])
            values["snapshotResponses"] = len(re.findall(r"LaunchBenchmark:\s+nativeSnapshotResult=", last))
            return values
        time.sleep(.15)
    raise RuntimeError("Launch marker missing: " + expected + "\n" + last[-2600:])

def p90(values):
    return sorted(values)[(9*len(values)+9)//10-1]

sp.run(["adb", "uninstall", PACKAGE], check=False, stdout=sp.DEVNULL)
adb("install", APK)
adb("shell", "cmd", "package", "compile", "-m", "speed", "-f", PACKAGE)
try:
    home = ("-f", "0x10000000")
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
            start = launch(*("-f", "0x10008000") if scenario == "warm" else home)
            values = markers("androidResume" if scenario == "hot" else "actionable")
            state = start.get("LaunchState", "").upper()
            if scenario == "fresh" and "candidate" in APK:
                assert "welcome" in values, values
            if scenario != "fresh":
                assert "welcome" not in values, values
            if scenario in ("cold", "warm"):
                assert values.get("rowCount") == 24, values
            if scenario == "hot":
                # Android can report UNKNOWN when it brings the same task forward
                # without a new first draw. Verify activity reuse with lifecycle markers.
                assert state == "HOT" or (state.startswith("UNKNOWN") and
                    ("brought to the front" in start.get("Warning", "") or
                     "delivered" in start.get("Warning", ""))), start
                assert "activityCreated" not in values, values
            else:
                assert state == ("COLD" if scenario in ("fresh", "cold") else "WARM"), start
            if scenario in ("warm", "hot"):
                assert adb("shell", "pidof", PACKAGE).strip() == pid
            rows.append({"ttid": int(start["TotalTime"]) if "TotalTime" in start else None,
                         "wait": int(start["WaitTime"]), **values})
        print(scenario, {k: [statistics.median(a), p90(a)] for k in rows[0]
              if (a := [row[k] for row in rows if row.get(k) is not None])}, flush=True)
    if "candidate" in APK:
        # Capture the actual Android starting window in an extra (untimed) dark launch.
        adb("shell", "cmd", "uimode", "night", "yes")
        adb("shell", "pm", "clear", PACKAGE)
        adb("logcat", "-c")
        launched = sp.Popen(["adb", "shell", "am", "start", "-W", "-n", ACTIVITY],
                            stdout=sp.DEVNULL)
        for index, delay in enumerate((0.10, 0.11, 0.14, 0.26)):
            time.sleep(delay)
            image = sp.check_output(["adb", "exec-out", "screencap", "-p"])
            Path(OUTPUT).with_name(f"native-launch-{index}.png").write_bytes(image)
        assert launched.wait() == 0
        assert "welcome" in markers("actionable")
        adb("shell", "cmd", "uimode", "night", "auto")
    Path(OUTPUT).write_text(json.dumps({"samples": samples, "api": adb("shell", "getprop", "ro.build.version.sdk").strip(),
        "abi": adb("shell", "getprop", "ro.product.cpu.abi").strip(), "apkBytes": Path(APK).stat().st_size,
        "memory": adb("shell", "dumpsys", "meminfo", PACKAGE)}, indent=2))
finally:
    adb("uninstall", PACKAGE)
