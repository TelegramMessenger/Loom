import os
import re
import shutil
import subprocess
import sys
import tempfile


def run(timer, program, *args):
    result = subprocess.run([*timer, program, *args], capture_output=True, text=True, env=dict(os.environ, LC_ALL="C"))
    if result.returncode:
        raise SystemExit(f"{program} exited with status {result.returncode}\n{result.stderr.strip()}".rstrip())
    return result


def measure(program, *args):
    if sys.platform == "linux":
        timer = shutil.which("time")
        if not timer:
            raise SystemExit("Install GNU time to measure elapsed time and peak RSS on Linux.")
        with tempfile.NamedTemporaryFile(mode="r") as report:
            result = run([timer, "-f", "%e %M", "-o", report.name], program, *args)
            seconds, kib = report.read().split()
        return result.stdout, seconds, int(kib) * 1024

    result = run(["/usr/bin/time", "-l"], program, *args)
    seconds = re.search(r"([\d.]+) real", result.stderr)[1]
    peak = re.search(r"(\d+)\s+maximum resident set size", result.stderr)[1]
    return result.stdout, seconds, int(peak)
