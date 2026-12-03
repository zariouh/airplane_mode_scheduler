"""Use the real Android Settings switch as a comparator to the SystemUI tile."""
import re
import time
import xml.etree.ElementTree as ET

from extended_trial import capture_platform_log, power_state, prepare
from trial import OUTPUT, device_ms, events, record, shell, state, display_size


def find_switch(label):
    for attempt in range(4):
        shell("rm -f /sdcard/awake-settings.xml")
        shell("uiautomator dump /sdcard/awake-settings.xml", timeout=18)
        raw = shell("cat /sdcard/awake-settings.xml", check=False)
        (OUTPUT / f"{label}-{attempt}.xml").write_text(raw)
        try:
            root = ET.fromstring(raw)
        except ET.ParseError:
            continue
        parent = {child: node for node in root.iter() for child in node}
        for node in root.iter("node"):
            if node.get("text", "").casefold() != "airplane mode":
                continue
            if not node.get("package", "").startswith("com.android.settings"):
                continue
            click = node
            while click is not None:
                if click.get("checkable") == "true" or click.get("clickable") == "true":
                    break
                click = parent.get(click)
            if click is None:
                continue
            switches = [item for item in click.iter() if item.get("checkable") == "true"]
            if switches:
                click = switches[-1]
            bounds = re.findall(r"\d+", click.get("bounds", ""))
            if len(bounds) == 4:
                x1, y1, x2, y2 = map(int, bounds)
                return (x1 + x2) // 2, (y1 + y2) // 2
        width, height = display_size()
        shell("input", "swipe", str(width // 2), str(height * 3 // 4), str(width // 2), str(height // 3), "280")
    return None


def main():
    for label in ("keep-awake", "lock-immediately"):
        prepare("natural")
        time.sleep(58)
        before_wake = power_state()
        shell("input", "keyevent", "KEYCODE_WAKEUP")
        shell("wm", "dismiss-keyguard")
        result = shell("am start -W -a android.settings.AIRPLANE_MODE_SETTINGS", check=False)
        location = find_switch(label)
        if location is None:
            record(label, before_wake=before_wake, result="system setting switch not located", launch=result)
            continue
        before_write = power_state()
        initial = state()
        x, y = location
        before = device_ms()
        if label == "lock-immediately":
            shell(f"input tap {x} {y}; input keyevent KEYCODE_SLEEP")
        else:
            shell("input", "tap", str(x), str(y))
        after = device_ms()
        final = state()
        time.sleep(20)
        observations = events("content_job", after=before)
        for event in observations:
            read = re.search(r"\bread_ms=(\d+)", event["detail"])
            read_ms = int(read[1]) if read else event["elapsed_ms"]
            event["delay_bounds_ms"] = [max(0, read_ms - after), max(0, read_ms - before + 10)]
        record(label, input="Android Settings actual switch", initial=initial, final=final,
               before_wake=before_wake, before_switch=before_write, after=power_state(),
               gesture_bracket_ms=[before, after], observed=observations)
        capture_platform_log()


if __name__ == "__main__":
    main()
