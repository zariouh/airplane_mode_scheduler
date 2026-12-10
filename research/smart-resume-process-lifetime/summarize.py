#!/usr/bin/env python3
"""Summarize downloaded delivery-probe evidence using only device elapsed time."""
from pathlib import Path
import re
import sys


def host_trials(path):
    current = None
    for line in path.read_text().splitlines():
        if " trial=" in line:
            if current is not None:
                yield current
            current = (line.split(" trial=", 1)[1], [], [])
        if current is None:
            continue
        if " lock_begin " in line:
            elapsed = float(line.split("device_elapsed_s=", 1)[1])
            current[1].append(elapsed)
        if any(marker in line for marker in ("kill ", "kill_inconclusive ", "trial_error ")):
            current[2].append(line.split(" ", 1)[1])
    if current is not None:
        yield current


def probe_events(folder, name):
    path = folder / f"{name}-final.txt"
    for line in path.read_text().splitlines():
        match = re.fullmatch(
            r"elapsed=(\d+) uptime=(\d+) wall=\d+ pid=(\d+) created=\d+ "
            r"importance=(\d+) cpu_ms=(\d+) (.*)",
            line,
        )
        if match is None:
            continue
        elapsed, uptime, pid, importance, cpu, text = match.groups()
        yield int(elapsed) / 1000, int(uptime) / 1000, pid, int(importance), int(cpu), text


def field(text, key, default=None):
    match = re.search(fr"(?:^| ){key}=([^ ]+)", text)
    return match.group(1) if match else default


for argument in sys.argv[1:]:
    evidence = Path(argument)
    print(evidence.name)
    for name, locks, complaints in host_trials(evidence / "host.txt"):
        events = list(probe_events(evidence, name))
        gets = [event for event in events if event[-1].startswith("would_evaluate_resume ")]
        received = [event for event in events if event[-1].startswith("screen_delivery off=true ")]
        alarms = [event for event in events if event[-1].startswith("alarm_set ")]
        alarm_due = {field(event[-1], "source"): int(field(event[-1], "due")) / 1000 for event in alarms}
        delivered_alarms = [
            (field(event[-1], "source"), event[0] - alarm_due[field(event[-1], "source")])
            for event in events
            if event[-1].startswith("evaluate ") and field(event[-1], "source") in alarm_due
        ]
        jobs = [event for event in events if event[-1].startswith("job_delivery ")]
        phases = [event for event in events if event[-1].startswith("fgs_")]
        print(f"  {name} locks={len(locks)} screen_offs={len(received)} alarms={len(alarms)} "
              f"alarm_late_s={[(source, round(elapsed, 3)) for source, elapsed in delivered_alarms]} "
              f"job_deliveries={[field(job[-1], 'id') for job in jobs]} "
              f"pids={','.join(dict.fromkeys(event[2] for event in events))}")
        for elapsed, uptime, pid, _, cpu, message in gets:
            preceding_locks = [lock for lock in locks if lock <= elapsed]
            lock_delay = f"{elapsed - preceding_locks[-1]:.3f}" if preceding_locks else "-"
            buffered = [event for event in received if event[0] <= elapsed and event[2] == pid]
            dispatch_delay = f"{elapsed - buffered[-1][0]:.3f}" if buffered else "-"
            print(f"    outcome {message} lock_delay_s={lock_delay} "
                  f"receipt_to_evaluation_s={dispatch_delay} uptime_s={uptime} pid_cpu_ms={cpu}")
        if phases:
            birth = phases[0][0]
            print("    fgs " + " ".join(f"{x[0] - birth:.3f}s:{x[-1]}" for x in phases))
        for complaint in complaints:
            print("    " + complaint)
