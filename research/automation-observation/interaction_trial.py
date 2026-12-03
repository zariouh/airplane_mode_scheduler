"""Exercise actual SystemUI toggles and the installable read-only lab on a disposable AVD."""
import re
import time
import xml.etree.ElementTree as ET

from extended_trial import capture_platform_log, power_state, prepare
from trial import OUTPUT, PACKAGE, device_ms, events, eventually, quick_settings_tile, record, set_airplane, shell, state


def center(node):
    x1, y1, x2, y2 = map(int, re.findall(r"\d+", node.get("bounds")))
    return str((x1 + x2) // 2), str((y1 + y2) // 2)


def lab_ui():
    shell("rm -f /sdcard/lab-ui.xml")
    shell("uiautomator dump /sdcard/lab-ui.xml", timeout=16)
    xml = shell("cat", "/sdcard/lab-ui.xml")
    (OUTPUT / "lab-ui.xml").write_text(xml)
    return list(ET.fromstring(xml).iter("node"))


def verify_lab():
    from trial import adb

    set_airplane(True)
    lab = "com.airplane.research.lab/com.airplane.research.observation.Probe$Lab"
    shell(f"am start -W -n '{lab}'")
    nodes = lab_ui()
    button = next(node for node in nodes if node.get("text", "").lower() == "arm a new two-hour trial")
    shell("input", "tap", *center(button))
    assert eventually(lambda: [event for event in events("arm") if "reason=initial result=1" in event["detail"]])
    shell("input", "keyevent", "KEYCODE_HOME")
    before = device_ms()
    set_airplane(False)
    delivered = eventually(lambda: events("content_job", after=before))
    assert delivered, "lab did not receive the airplane-mode change"
    shell(f"am start -W -n '{lab}'")
    nodes = lab_ui()
    refresh = next(node for node in nodes if node.get("text", "").lower() == "refresh log")
    shell("input", "tap", *center(refresh))
    nodes = lab_ui()
    assert any("Latest callback at" in node.get("text", "") for node in nodes), "lab log did not show its job"
    button = next(node for node in nodes if node.get("text", "").lower() == "stop trial")
    shell("input", "tap", *center(button))
    assert "Could not find job" in shell(
        "cmd", "jobscheduler", "get-job-state", "com.airplane.research.lab", "81", check=False
    )
    record("installable lab smoke test", observed=delivered, ui_log_present=True, stopped_registration=True)
    adb("uninstall", "com.airplane.research.lab")


def exercise(label, *, unlock=False, relock=False, round_trip=False):
    pre_wake = power_state()
    shell("input", "keyevent", "KEYCODE_WAKEUP")
    if unlock:
        shell("wm", "dismiss-keyguard")
    time.sleep(0.65)
    tile = quick_settings_tile()
    if tile is None:
        record(label, before_wake=pre_wake, result="Quick Settings tile not located, no substitute measurement")
        return
    x, y, description = tile
    initial = state()
    before = device_ms()
    if relock:
        shell(f"input tap {x} {y}; input keyevent KEYCODE_SLEEP")
    elif round_trip:
        shell(f"input tap {x} {y}; input tap {x} {y}")
    else:
        shell("input", "tap", str(x), str(y))
    after = device_ms()
    final = state()
    wait_seconds = 25
    time.sleep(wait_seconds)
    observed = events("content_job", after=before)
    for event in observed:
        event["delay_bounds_ms"] = [max(0, event["elapsed_ms"] - after),
                                    max(0, event["elapsed_ms"] - before + 10)]
    record(label, before_wake=pre_wake, after_interaction=power_state(), tile=description,
           input="actual SystemUI tap", gesture_bracket_ms=[before, after], initial=initial, final=final,
           observed=observed, waited_seconds=wait_seconds, pid=shell("pidof", PACKAGE, check=False))


def main():
    assert shell("getprop", "ro.kernel.qemu") == "1"
    verify_lab()
    # Pin the system tile on the first page of the disposable device. Its click is unmodified.
    shell("settings", "put", "secure", "sysui_qs_tiles", "airplane,internet,bt,flashlight,rotation,battery")
    for label, flags in (("wake and continue using", {"unlock": True}),
                         ("wake, toggle, and immediately sleep", {"unlock": True, "relock": True}),
                         ("toggle from swipe keyguard", {}),
                         ("quick OFF then ON", {"unlock": True, "round_trip": True})):
        shell("cmd", "statusbar", "collapse")
        prepare("natural")
        time.sleep(56)
        exercise(label, **flags)
        capture_platform_log()


if __name__ == "__main__":
    main()
