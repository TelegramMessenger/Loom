import argparse
import io
import os
import re
import statistics
import subprocess
import tarfile
from pathlib import Path

parser = argparse.ArgumentParser(description="Run the Swift and the Rust clock benchmarks alternately on one core and print the medians.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--runs", type=int, default=3)
parser.add_argument("--core", default=str(min(os.sched_getaffinity(0))), help="core for taskset")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
last_with_swift_timeline = "f4b8d98af"
archive = subprocess.check_output(["git", "archive", last_with_swift_timeline, "Sources/LoomGeometry", "Sources/LoomCoreAnimation"], cwd=crate.parents[1])
tarfile.open(fileobj=io.BytesIO(archive)).extractall(out / "swift", filter="data")
sources = out / "swift" / "Sources"
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"))
swiftc = os.environ.get("SWIFTC", "swiftc")
module, obj, swift_program = out / "LoomGeometry.swiftmodule", out / "geometry.o", out / "swift-bench"
rust_program = out / "target" / "release" / "examples" / "bench"
flags = ["-O", "-wmo", "-package-name", "Loom", "-module-cache-path", str(out / "modules")]
subprocess.run([swiftc, *flags, "-parse-as-library", "-emit-object", "-emit-module", "-module-name", "LoomGeometry",
                "-emit-module-path", module, *sorted((sources / "LoomGeometry").glob("*.swift")), "-o", obj], check=True, cwd=out)
(out / "main.swift").write_text((crate / "bench.swift").read_text())
subprocess.run([swiftc, *flags, "-I", out, *sorted((sources / "LoomCoreAnimation").glob("*.swift")), out / "main.swift", obj, "-o", swift_program],
               check=True, cwd=out)
subprocess.run(["cargo", "build", "--release", "--offline", "-j", "6", "--manifest-path", crate / "Cargo.toml", "--example", "bench"], env=env, check=True)


def run(program):
    done = subprocess.run(["taskset", "-c", args.core, program], capture_output=True, text=True)
    if done.returncode and "affinity" in done.stderr:
        print("could not pin to core", args.core, ": running without taskset")
        done = subprocess.run([program], capture_output=True, text=True)
    if done.returncode:
        raise SystemExit(f"{program.name} stopped with {done.returncode}: {done.stderr[:400]}")
    rows = {}
    for line in done.stdout.splitlines():
        name, *rest = [part.strip() for part in line.split("|")]
        rows[name] = rest
    return rows


results = {"swift": [], "rust": []}
for _ in range(args.runs):
    print("load", open("/proc/loadavg").read().strip())
    results["swift"].append(run(swift_program))
    results["rust"].append(run(rust_program))


def figures(rest):
    text = " | ".join(rest)
    found = {}
    for key, pattern in {"median": r"median ([\d.]+) ms", "p99": r"p99 ([\d.]+) ms", "worst": r"worst ([\d.]+) ms", "peak": r"peak ([\d.]+) MB", "each": r"([\d.]+) ns each"}.items():
        match = re.search(pattern, text)
        if match:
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
    ratio = middle("swift", name, keys[0]) / max(1e-12, middle("rust", name, keys[0]))
    print(f"| {name}{unit} | " + " | ".join(cells["swift"]) + " | " + " | ".join(cells["rust"]) + f" | {ratio:.1f} |")
