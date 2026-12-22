import os
import re
import statistics
import subprocess
import sys
import time
from pathlib import Path

runs = int(sys.argv[1]) if len(sys.argv) > 1 else 3
sdk = Path(os.getenv("ANDROID_HOME", Path.home() / "Library/Android/sdk"))
device = os.getenv("ANDROID_SERIAL", "emulator-5554")
package = "org.telegram.loom.android"
activity = package + "/org.telegram.loom.android.LoomActivity"
test_runner = "org.telegram.loom.android.test/org.telegram.loom.android.test.ImeInstrumentation"


def adb(*args):
    return subprocess.check_output([sdk / "platform-tools/adb", "-s", device, *args]).decode()


def shell(*args):
    return adb("shell", *args).strip()


def logs(pid):
    return adb("logcat", "-d", "--pid=" + pid, "-s", "LoomAndroid:I")


def meminfo():
    out = shell("dumpsys", "meminfo", package)
    pss = re.search(r"TOTAL PSS:\s+(\d+)", out)
    rss = re.search(r"TOTAL RSS:\s+(\d+)", out)
    return int(pss[1]) if pss else 0, int(rss[1]) if rss else 0


if adb("emu", "avd", "name").splitlines()[0] != "tgandroid":
    raise RuntimeError("Select tgandroid via ANDROID_SERIAL")

model = shell("getprop", "ro.product.model")
release = shell("getprop", "ro.build.version.release")
api = shell("getprop", "ro.build.version.sdk")
abi = shell("getprop", "ro.product.cpu.abi")
print(f"Device: {model} (Android {release}, API {api}, {abi})")

for run in range(1, runs + 1):
    adb("logcat", "-c")
    launch = shell("am", "start", "-S", "-W", "-n", activity)
    if "LaunchState: COLD" not in launch:
        raise RuntimeError(launch)
    startup_ms = int(re.search(r"TotalTime: (\d+)", launch)[1])
    pid = shell("pidof", package)
    first_present_ms = None
    for _ in range(80):
        match = re.search(r"first_present_us=(\d+)", logs(pid))
        if match:
            first_present_ms = int(match[1]) / 1000.0
            break
        time.sleep(0.05)
    if first_present_ms is None:
        raise RuntimeError("Timed out waiting for first_present_us")

    time.sleep(0.35)
    shell("input", "tap", "360", "320")
    ime_ok = False
    for _ in range(40):
        dump = shell("dumpsys", "input_method")
        if "LoomInputConnection" in dump and "mInputShown=true" in dump:
            ime_ok = True
            break
        time.sleep(0.1)
    if not ime_ok:
        raise RuntimeError("Soft keyboard did not connect to LoomInputConnection")

    shell("input", "keyevent", "HOME")
    time.sleep(0.5)
    shell("am", "start", "-W", "-n", activity)
    time.sleep(0.5)
    if shell("pidof", package) != pid or logs(pid).count("first_present_us=") != 1:
        raise RuntimeError("Resume restarted the app")

    idle_pss_kb, idle_rss_kb = meminfo()
    inst = shell("am", "instrument", "-w", test_runner)
    if "INSTRUMENTATION_RESULT: status=PASS" not in inst or "INSTRUMENTATION_CODE: -1" not in inst:
        raise RuntimeError("Instrumentation failed:\n" + inst)

    metrics = dict(re.findall(r"INSTRUMENTATION_RESULT:\s+([a-z0-9_]+)=(.+)", inst))
    print(
        f"Run {run}: startup={startup_ms}ms first_present={first_present_ms:.2f}ms "
        f"submit_p50={metrics['submit_p50_ms']}ms submit_p95={metrics['submit_p95_ms']}ms "
        f"present_p50={metrics['present_p50_ms']}ms present_p95={metrics['present_p95_ms']}ms "
        f"present_max={metrics['present_max_ms']}ms swaps={metrics['focus_swaps']} "
        f"stale_rejected={metrics['stale_rejected']} idle_pss={idle_pss_kb}KB "
        f"post_ime_pss={metrics['pss_kb']}KB peak_rss={metrics['peak_rss_kb']}KB"
    )
