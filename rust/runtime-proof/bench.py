import argparse
import json
import os
from pathlib import Path
from statistics import median
import subprocess
import tempfile
import threading

from corpus import OUT, ROOT
from replay import host_environment

OPEN_TIMEOUT = 60


def windows_resident_bytes(pid):
    import ctypes
    from ctypes import wintypes

    class ProcessMemoryCounters(ctypes.Structure):
        _fields_ = [
            ("cb", wintypes.DWORD),
            ("PageFaultCount", wintypes.DWORD),
            ("PeakWorkingSetSize", ctypes.c_size_t),
            ("WorkingSetSize", ctypes.c_size_t),
            ("QuotaPeakPagedPoolUsage", ctypes.c_size_t),
            ("QuotaPagedPoolUsage", ctypes.c_size_t),
            ("QuotaPeakNonPagedPoolUsage", ctypes.c_size_t),
            ("QuotaNonPagedPoolUsage", ctypes.c_size_t),
            ("PagefileUsage", ctypes.c_size_t),
            ("PeakPagefileUsage", ctypes.c_size_t),
        ]

    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    open_process = kernel.OpenProcess
    open_process.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
    open_process.restype = wintypes.HANDLE
    memory_info = kernel.K32GetProcessMemoryInfo
    memory_info.argtypes = (wintypes.HANDLE, ctypes.POINTER(ProcessMemoryCounters), wintypes.DWORD)
    memory_info.restype = wintypes.BOOL
    close_handle = kernel.CloseHandle
    close_handle.argtypes = (wintypes.HANDLE,)
    close_handle.restype = wintypes.BOOL

    query_limited_information = 0x1000
    handle = open_process(query_limited_information, False, pid)
    if not handle:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        counters = ProcessMemoryCounters()
        counters.cb = ctypes.sizeof(counters)
        if not memory_info(handle, ctypes.byref(counters), counters.cb):
            raise ctypes.WinError(ctypes.get_last_error())
        return counters.WorkingSetSize
    finally:
        if not close_handle(handle):
            raise ctypes.WinError(ctypes.get_last_error())


def resident_bytes(pid):
    if os.name == "nt":
        return windows_resident_bytes(pid)
    return int(subprocess.check_output(["ps", "-o", "rss=", "-p", str(pid)])) * 1024


def measure_rust(rust, bundle, env):
    command = [rust, bundle, "measure", bundle / "hosts", bundle / "projection"]
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=env) as process:
        try:
            expired = threading.Event()

            def stop():
                expired.set()
                process.kill()

            timer = threading.Timer(OPEN_TIMEOUT, stop)
            timer.start()
            try:
                opened = process.stdout.readline().strip()
            finally:
                timer.cancel()
                timer.join()
            if expired.is_set():
                raise subprocess.TimeoutExpired(command, OPEN_TIMEOUT)
            if not opened:
                raise RuntimeError("Rust could not open the list")
            rss = resident_bytes(process.pid)
            remaining, _ = process.communicate("\n", timeout=60)
        except BaseException:
            process.kill()
            process.wait()
            raise
        if process.returncode:
            raise RuntimeError("Rust benchmark failed")
        return [opened + f"\t{rss}"] + [line + "\t0" for line in remaining.splitlines()]


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--recorder", type=Path, default=OUT / "swift/release/loom-runtime-record")
    parser.add_argument("--bundles", type=Path, default=OUT / "proof/bench")
    parser.add_argument("--prepared", action="store_true")
    parser.add_argument("--rust", type=Path)
    args = parser.parse_args()
    os.environ.update(TZ="UTC", LC_ALL="C")
    folder = args.bundles
    folder.mkdir(parents=True, exist_ok=True)
    if not args.prepared:
        sources = folder / "sources"
        subprocess.run([args.recorder, "generate", sources], check=True)
        scene = ROOT / "Benchmarks/LoomLayoutBench/Scenes/Scenarios"
        for name in ("chatlist-live.loom", "kit.loom"):
            (sources / name).write_bytes((scene / name).read_bytes())
        pages = {"list": sources / "chatlist-live.loom", "game": sources / "gallery/g3d-lighting/page.loom"}
        for key, page in pages.items():
            subprocess.run([args.recorder, "prepare", page, folder / key], check=True)

    if args.rust:
        bundle = folder / "list"
        with tempfile.TemporaryDirectory(dir=bundle) as temporary:
            staged = Path(temporary)
            hosts = staged / "hosts"
            hosts.write_bytes(b"")
            projection = staged / "projection"
            with projection.open("wb") as out:
                subprocess.run([args.recorder, "project", bundle, hosts], stdout=out, check=True)
            hosts.replace(bundle / "hosts")
            projection.replace(bundle / "projection")
        env = host_environment(args.recorder, bundle, bundle)

    expected_operations = {
        "list": {"open default", "update", "scrollIfPresent", "idle"},
        "game": {"frame"},
    }
    samples: dict[str, list[float]] = {}
    for run in range(1, 6):
        for page in (("list",) if args.rust else ("list", "game")):
            if args.rust:
                rows = measure_rust(args.rust, bundle, env)
            else:
                rows = subprocess.check_output([args.recorder, "bench", folder / page], text=True).splitlines()
            expected = expected_operations[page]
            observations: dict[str, tuple[str, str]] = {}
            for row in rows:
                _, op, duration, rss = row.split("\t")
                if op not in expected:
                    continue
                if op in observations:
                    raise ValueError(f"{page} run {run}: duplicate operation {op!r}")
                observations[op] = (duration, rss)
            missing = expected - observations.keys()
            if missing:
                raise ValueError(
                    f"{page} run {run}: missing operations: {', '.join(sorted(missing))}"
                )
            for op, (duration, rss) in observations.items():
                if page == "list" and op == "open default":
                    samples.setdefault("open page RSS (MiB)", []).append(int(rss) / 1048576)
                samples.setdefault(page + " " + op + " (ms)", []).append(int(duration) / 1e6)
    for name, values in samples.items():
        print(f"{name}: {median(values):.4f} [{min(values):.4f}, {max(values):.4f}]")
    (folder / ("rust-samples.json" if args.rust else "samples.json")).write_text(json.dumps(samples, indent=2) + "\n")


if __name__ == "__main__":
    main()
