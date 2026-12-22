import math
import os
import re
import statistics
import struct
import subprocess
import sys
import time
from pathlib import Path

def check_no_tap_after_drag(before_log, after_log):
    before_taps = before_log.count("tap ")
    after_taps = after_log.count("tap ")
    if after_taps != before_taps:
        raise RuntimeError(f"Drag emitted unexpected tap ({before_taps} -> {after_taps})")


def check_zero_suspended_presents(paused_frames, resumed_frames):
    if resumed_frames != paused_frames:
        raise RuntimeError(
            f"Presented frames while suspended ({paused_frames} -> {resumed_frames})"
        )


def wait_until_settled(capture, timeout_s=3.0, interval_s=0.2, sleep_fn=time.sleep, clock_fn=time.monotonic):
    deadline = clock_fn() + timeout_s
    previous = capture()
    while clock_fn() < deadline:
        sleep_fn(interval_s)
        current = capture()
        if current == previous:
            return current
        previous = current
    raise RuntimeError(f"List did not settle within {timeout_s:.1f}s")


def run_selftest():
    check_no_tap_after_drag("frame_us=100\n", "frame_us=100\nframe_us=200\n")
    try:
        check_no_tap_after_drag("frame_us=100\n", "frame_us=100\ntap 10.0 20.0\n")
    except RuntimeError:
        pass
    else:
        raise AssertionError("Expected tap-after-drag check to fail")

    check_zero_suspended_presents(12, 12)
    try:
        check_zero_suspended_presents(12, 13)
    except RuntimeError:
        pass
    else:
        raise AssertionError("Expected suspended-presents check to fail")

    frames = iter([b"a", b"b", b"c", b"c"])
    now = [0.0]
    settled = wait_until_settled(
        lambda: next(frames),
        timeout_s=3.0,
        interval_s=0.2,
        sleep_fn=lambda dt: now.__setitem__(0, now[0] + dt),
        clock_fn=lambda: now[0],
    )
    if settled != b"c":
        raise AssertionError(f"Unexpected settled frame: {settled!r}")

    counter = [0]
    now = [0.0]
    def moving():
        counter[0] += 1
        return str(counter[0]).encode()
    try:
        wait_until_settled(
            moving,
            timeout_s=1.0,
            interval_s=0.2,
            sleep_fn=lambda dt: now.__setitem__(0, now[0] + dt),
            clock_fn=lambda: now[0],
        )
    except RuntimeError:
        pass
    else:
        raise AssertionError("Expected never-settling list to raise RuntimeError")

    print("smoke.py selftest: ok")


if __name__ == "__main__" and "--selftest" in sys.argv[1:]:
    run_selftest()
    sys.exit(0)

output = Path(sys.argv[1] if len(sys.argv) > 1 else "build/shots")
output.mkdir(parents=True, exist_ok=True)
sdk = Path(os.getenv("ANDROID_HOME", Path.home() / "Library/Android/sdk"))
device = os.getenv("ANDROID_SERIAL", "emulator-5554")
package = "org.telegram.loom.android"
activity = package + "/org.telegram.loom.android.LoomActivity"


def adb(*args):
    return subprocess.check_output([sdk / "platform-tools/adb", "-s", device, *args])


def shell(*args):
    return adb("shell", *args).decode().strip()


def logs(pid):
    return adb("logcat", "-d", "--pid=" + pid, "-s", "LoomAndroid:I").decode()


def body():
    raw = adb("exec-out", "screencap")
    width, height, fmt = struct.unpack_from("<III", raw)
    if (width, height) != (1080, 2400) or fmt not in (1, 2):
        raise RuntimeError("Expected Pixel 8 portrait RGBA or RGBX")
    pixels = memoryview(raw)[-width * height * 4:]
    return b"".join(pixels[row * width * 4:(row * width + 1020) * 4] for row in range(450, 2150))


def shot(name):
    png = adb("exec-out", "screencap", "-p")
    if not png.startswith(b"\x89PNG") or package not in shell("dumpsys", "window").split("mCurrentFocus=")[-1].splitlines()[0]:
        raise RuntimeError("LoomAndroid is not in the foreground")
    (output / (name + ".png")).write_bytes(png)


if adb("emu", "avd", "name").splitlines()[0] != b"tgandroid":
    raise RuntimeError("Select tgandroid via ANDROID_SERIAL")
if "1080x2400" not in shell("wm", "size") or "420" not in shell("wm", "density"):
    raise RuntimeError("Expected the Pixel 8 display profile")

startup, present = [], []
for _ in range(5):
    launch = shell("am", "start", "-S", "-W", "-n", activity)
    if "LaunchState: COLD" not in launch:
        raise RuntimeError(launch)
    startup.append(int(re.search(r"TotalTime: (\d+)", launch)[1]))
    pid = shell("pidof", package)
    for _ in range(80):
        match = re.search(r"first_present_us=(\d+)", logs(pid))
        if match:
            present.append(int(match[1]) / 1000)
            break
        time.sleep(0.1)
    else:
        raise RuntimeError(logs(pid))
    time.sleep(0.45)

shot("settings")
initial = body()
before_drag_log = logs(pid)
before = before_drag_log.count("frame_us=")
for y1, y2 in [(1850, 850), (850, 1850), (1850, 850)]:
    shell("input", "swipe", "520", str(y1), "520", str(y2), "650")
    time.sleep(0.35)
trace = logs(pid)
check_no_tap_after_drag(before_drag_log, trace)
samples = sorted(int(v) / 1000 for v in re.findall(r"frame_us=(\d+)", trace)[before:])
if len(samples) < 10:
    raise RuntimeError("Too few swipe frames")
scrolled = wait_until_settled(body)
shot("scrolled")
if scrolled == initial:
    raise RuntimeError("Swiping did not move the settings list")
shell("input", "tap", "360", "300")
time.sleep(0.45)
shot("search")
if body() == scrolled:
    raise RuntimeError("Tapping Search did not change the screen")
shell("input", "keyevent", "BACK")
time.sleep(0.4)
if shell("pidof", package) != pid or "tap " not in logs(pid) or body() != scrolled:
    raise RuntimeError("Input failed")
for cycle in range(20):
    shell("input", "keyevent", "HOME")
    time.sleep(0.3)
    paused_frames = logs(pid).count("frame_us=")
    time.sleep(0.3)
    check_zero_suspended_presents(paused_frames, logs(pid).count("frame_us="))
    shell("am", "start", "-W", "-n", activity)
    time.sleep(0.3)
    if shell("pidof", package) != pid or logs(pid).count("first_present_us=") != 1 or body() != scrolled:
        raise RuntimeError(f"Resume failed on cycle {cycle + 1}")
(output / "frames.log").write_text(logs(pid))
summary = (
    f"Cold am start -W TotalTime (ms) {startup}, median {statistics.median(startup)}\n"
    f"android_main to first queue.present return (ms) {present}, median {statistics.median(present)}\n"
    f"Swipe frames {len(samples)}, layout through queue.present return (ms) "
    f"median {statistics.median(samples):.3f}, p95 {samples[math.ceil(len(samples) * .95) - 1]:.3f}\n"
)
(output / "timings.txt").write_text(summary)
print(summary)
