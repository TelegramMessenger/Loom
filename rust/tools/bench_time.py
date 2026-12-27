import os
import re
import shutil
import subprocess
import sys
import tempfile


def run(timer, program, args, stream, env):
    result = subprocess.run([*timer, program, *args], input=stream, capture_output=True, env=env)
    if result.returncode:
        error = result.stderr.decode(errors="replace").strip()
        raise SystemExit(f"{program} exited with status {result.returncode}\n{error}".rstrip())
    return result


def measure_bytes(program, *args, stream=None, env=None):
    env = {**os.environ, **(env or {}), "LC_ALL": "C"}
    if sys.platform == "linux":
        timer = shutil.which("time")
        if not timer:
            raise SystemExit("Install GNU time to measure elapsed time and peak RSS on Linux.")
        with tempfile.NamedTemporaryFile(mode="r") as report:
            result = run([timer, "-f", "%e %M", "-o", report.name], program, args, stream, env)
            seconds, kib = report.read().split()
        return result.stdout, result.stderr, seconds, int(kib) * 1024

    result = run(["/usr/bin/time", "-l"], program, args, stream, env)
    reports = list(re.finditer(rb"[ \t]*(\d+\.\d+) real\b", result.stderr))
    if not reports:
        raise SystemExit(f"Missing elapsed time for {program}")
    elapsed = reports[-1]
    peak = re.search(rb"(\d+)\s+maximum resident set size", result.stderr[elapsed.end():])
    if not peak:
        raise SystemExit(f"Missing peak RSS for {program}")
    return result.stdout, result.stderr[:elapsed.start()], elapsed[1].decode(), int(peak[1])


def measure(program, *args):
    output, _, seconds, peak = measure_bytes(program, *args)
    return output.decode(), seconds, peak
