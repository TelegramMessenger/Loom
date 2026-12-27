import argparse
import os
import re
import shutil
import statistics
import subprocess
import sys
from pathlib import Path

from swift_clock import build_swift_clock

parser = argparse.ArgumentParser(description="Run the Swift and the Rust clock benchmarks alternately on one core where possible and print the medians.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--runs", type=int, default=3)
parser.add_argument("--core", help="core for taskset (default: first available CPU)")
args = parser.parse_args()
taskset = shutil.which("taskset") if sys.platform.startswith("linux") else None
core = args.core
if taskset and core is None and hasattr(os, "sched_getaffinity"):
    core = str(min(os.sched_getaffinity(0)))
if not taskset or core is None:
    print("Running without CPU pinning")
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
swift_program = build_swift_clock(out, "bench.swift", "swift-bench")
rust_program = out / "target" / "release" / "examples" / "bench"
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"))
subprocess.run(["cargo", "build", "--release", "--offline", "-j", "6", "--manifest-path", crate / "Cargo.toml", "--example", "bench"], env=env, check=True)


def run(program):
    prefix = [taskset, "-c", core] if taskset and core is not None else []
    if sys.platform == "darwin":
        prefix = ["/usr/bin/time", "-l", *prefix]
    done = subprocess.run([*prefix, program], capture_output=True, text=True)
    if taskset and core is not None and done.returncode and "affinity" in done.stderr:
        print("could not pin to core", core, ": running without taskset")
        done = subprocess.run([program], capture_output=True, text=True)
    if done.returncode:
        raise SystemExit(f"{program.name} stopped with {done.returncode}: {done.stderr[:400]}")
    if sys.platform == "darwin":
        peak = re.search(r"(\d+)\s+maximum resident set size", done.stderr)
        if peak:
            print(f"{program.name} process peak RSS: {int(peak[1]) / 2**20:.1f} MiB")
    rows = {}
    for line in done.stdout.splitlines():
        name, *rest = [part.strip() for part in line.split("|")]
        rows[name] = rest
    return rows


results = {"swift": [], "rust": []}
for _ in range(args.runs):
    if Path("/proc/loadavg").is_file():
        print("load", Path("/proc/loadavg").read_text().strip())
    results["swift"].append(run(swift_program))
    results["rust"].append(run(rust_program))


def figures(rest):
    text = " | ".join(rest)
    found = {}
    for key, pattern in {"median": r"median ([\d.]+) ms", "p99": r"p99 ([\d.]+) ms", "worst": r"worst ([\d.]+) ms", "peak": r"peak ([\d.]+) MB", "each": r"([\d.]+) ns each"}.items():
        match = re.search(pattern, text)
        if match and (key != "peak" or float(match.group(1)) > 0):
            found[key] = float(match.group(1))
    return found


def middle(system, name, key):
    values = [figures(run[name]).get(key) for run in results[system]]
    return statistics.median(values) if None not in values else None


print("| scene | Swift median | p99 | worst | peak MB | Rust median | p99 | worst | peak MB | times faster (median) |")
print("|---|---|---|---|---|---|---|---|---|---|")
for name in results["swift"][0]:
    keys = ["each"] if "each" in figures(results["swift"][0][name]) else ["median", "p99", "worst", "peak"]
    unit = " ns" if keys == ["each"] else " ms"
    cells = {system: [f"{middle(system, name, key):.4g}" if middle(system, name, key) is not None else "" for key in keys] + [""] * (4 - len(keys)) for system in results}
    swift, rust = (middle(system, name, keys[0]) for system in results)
    ratio = f"{swift / rust:.1f}" if swift and rust else ""
    print(f"| {name}{unit} | " + " | ".join(cells["swift"]) + " | " + " | ".join(cells["rust"]) + f" | {ratio} |")
