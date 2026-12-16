"""Summarize the disposable four-way run. No production preferences or raw shell output."""
import csv
from datetime import datetime
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET


def elapsed(text, pattern):
    return int(re.search(pattern + r" elapsed(?:Ms)?=(\d+)", text)[1])


def wall(line):
    return datetime.fromisoformat(line.split()[0].replace("Z", "+00:00"))


def summarize(folder, method):
    data = (folder / f"{method}-events.txt").read_text()
    result = (folder / f"{method}.txt").read_text()
    if "OK (1 test)" not in result:
        return {"image": folder.name, "method": method, "result": "inspect failed fixture"}
    if (folder / f"{method}-final-setting.txt").read_text().strip() != "0" or (
        "protected OFF confirmed and ownership released" not in data
    ):
        raise ValueError("Missing original OFF confirmation")
    state = ET.parse(folder / f"{method}-state.xml")
    trace = state.findtext('.//string[@name="boundedDiagnosticTrace"]')
    lines = trace.splitlines()
    interrupt = elapsed(data, f"{method} interrupt")
    lock = elapsed(data, f"{method} lock")
    answers = [line for line in lines if "Auto-resume evaluated" in line]
    authorized = next(line for line in answers if "commandAuthorized=true" in line)
    command = next(line for line in lines if "bounded automatic command wake lock acquired" in line)
    identity = command.split()[2]
    submitted = next(line for line in lines if identity in line and "submitted elapsedMs=" in line)
    submit_time = elapsed(submitted, "submitted")
    confirmed = next(line for line in lines if identity in line and "Consumed completion" in line)
    if "outcome=SUCCESS after=true" not in confirmed:
        raise ValueError("Missing ON confirmation")
    # The device clock is advanced AFTER cleanup. Only convert local timestamp
    # differences around submission, before the jump to the scheduled OFF.
    def relative(line):
        return submit_time - lock + round((wall(line) - wall(submitted)).total_seconds() * 1000)

    released = next(line for line in lines if identity in line and "wake lock finished" in line)
    samples = [line for line in data.splitlines() if " sample pid=" in line]
    cpu = [int(re.search(r"cpuMs=(\d+)", line)[1]) for line in samples]
    memory = re.findall(r"VmRSS:\s*(\d+)", "\n".join(samples))
    observed = (folder / f"{method}-observer.txt").read_text()
    lifetime = re.search(r"Listener removed lifetimeMs=(\d+)", observed)
    cleanup = re.search(r"elapsed=(\d+).*Listener removed", observed)
    received = re.search(r"SCREEN_OFF received=(\d+)", observed)
    sample_ticks = [
        sum(map(int, re.search(r"userTicks=(\d+) kernelTicks=(\d+)", line).groups()))
        for line in samples if line.split("sample pid=")[1].split()[0] != line.split("pid=")[-1].split()[0]
    ]
    return {
        "image": folder.name, "method": method, "result": "ON and OFF",
        "detection_ms": int(re.search(r"detected=(\d+)", data)[1]) - interrupt,
        "input_to_authorized_ms": relative(authorized),
        "input_to_submitted_ms": submit_time - lock,
        "input_to_test_write_ms": elapsed(data[data.index(f"{method} lock"):], "dispatch target=true") - lock,
        "input_to_success_ms": relative(confirmed),
        "evaluations": len(answers),
        "resume_alarm_registrations": trace.count("Auto-resume wakeup registered"),
        "deferred_jobs": trace.count("Smart Resume deferred job registered"),
        "main_screen_registrations": trace.count("screen-state listener registered=true"),
        "observer_registrations": observed.count("Listener registered"),
        "observer_off_events": observed.count("SCREEN_OFF received="),
        "observer_ms": lifetime[1] if lifetime else "",
        "observer_edge_to_cleanup_ms": int(cleanup[1]) - int(received[1]) if received and cleanup else "",
        "observer_cpu_tick_delta": sample_ticks[-1] - sample_ticks[0] if len(sample_ticks) == 2 else "",
        "instrumented_span_ms": elapsed(data, "ownership released") - elapsed(data, "swipe lock verified"),
        "observer_fallbacks": trace.count("observer fallback to Android-managed"),
        "command_wake_locks": trace.count("bounded automatic command wake lock acquired"),
        "wake_lock_trace_interval_ms": relative(released) - relative(command),
        "main_sample_interval_ms": elapsed(samples[-1], ".*") - elapsed(samples[0], ".*"),
        "main_cpu_delta_ms": cpu[-1] - cpu[0],
        "rss_samples_kib": " ".join(memory),
        "fixture_writes": data.count("dispatch target="),
    }


if __name__ == "__main__":
    rows = [summarize(Path(folder), method) for folder in sys.argv[1:]
            for method in ("standard", "scheduled", "managed", "observer")]
    writer = csv.DictWriter(sys.stdout, lineterminator="\n", fieldnames=list(dict.fromkeys(k for row in rows for k in row)))
    writer.writeheader()
    writer.writerows(rows)
