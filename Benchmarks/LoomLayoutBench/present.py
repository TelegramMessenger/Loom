#!/usr/bin/env python3
import argparse
import bisect
import concurrent.futures
import fnmatch
import json
import os
import shutil
import signal
import subprocess
import tempfile
import time
import xml.etree.ElementTree as ET

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
TEMP = tempfile.gettempdir()
CASES = [("gpui", "inertia"), ("ca", "inertia"), ("ca", "touches"), ("gpui", "touches")]
SWAP = (0x31, 0xCA, 0xB, 0)
FREE_BYTES, TRACE_BYTES = 6e9, 1e9


def output(*command):
    return subprocess.run(command, capture_output=True, text=True).stdout.strip()


def helpers(recorder):
    return output("pgrep", "-P", str(recorder)).split()


def held(processes):
    names = output("lsof", "-F", "n", "-p", ",".join(processes)).splitlines() if processes else []
    return {name[1:] for name in names if fnmatch.fnmatch(os.path.basename(name), "instruments*.ktrace")}


def discard(paths, started):
    for path in filter(os.path.exists, paths):
        if set(output("lsof", "-t", path).split()) <= started:
            os.remove(path)
        else:
            print(f"left in place, another process has it open: {path}")


def size(path):
    try:
        return os.path.getsize(path)
    except OSError:
        return 0


def record(trace, seconds, pid, begin):
    if output("pgrep", "-x", "xctrace"):
        raise SystemExit("another xctrace is recording")
    log_path, reason, begun, started, files = trace + ".log", None, False, set(), set()
    limit = time.time() + seconds + 45
    with open(log_path, "w") as log:
        xctrace = subprocess.Popen(["/usr/bin/xctrace", "record", "--instrument", "Core Animation Server", "--attach", str(pid),
                                    "--time-limit", f"{seconds}s", "--output", trace, "--no-prompt"], stdout=log, stderr=log)
        try:
            while xctrace.poll() is None:
                time.sleep(0.4)
                if not begun and "Starting recording" in open(log_path).read():
                    begun = True
                    begin()
                if not files:
                    started.update(helpers(xctrace.pid))
                    files |= held(started)
                used, free = sum(map(size, files)), shutil.disk_usage(TEMP).free
                if used > TRACE_BYTES or free < FREE_BYTES or time.time() > limit:
                    reason = f"recording stopped at {used / 1e6:.0f} MB of temporary data with {free / 1e9:.1f} GB free"
                    break
        finally:
            files |= held(started)
            if xctrace.poll() is None:
                xctrace.send_signal(signal.SIGINT)
                try:
                    xctrace.wait(timeout=20)
                except subprocess.TimeoutExpired:
                    xctrace.kill()
                    xctrace.wait()
            discard(files, started)
    if reason or xctrace.returncode or not begun:
        raise SystemExit(reason or open(log_path).read())


def table(trace, query):
    path = trace + ".xml"
    with open(path, "w") as file:
        subprocess.run(["/usr/bin/xctrace", "export", "--input", trace, "--xpath", "/trace-toc/run/data/table" + query], stdout=file, check=True)
    return path


def swaps(trace):
    clock = ET.parse(table(trace, '[@schema="time-info"]')).getroot()
    numer, denom = (int(field.text) for field in clock.iter("mach-timebase-info-field"))
    wanted = {"kdebug-class", "kdebug-subclass", "kdebug-code", "kdebug-func", "kdebug-arg"}
    known, found = {}, {}
    for _, row in ET.iterparse(table(trace, '[@schema="kdebug" and contains(@codes, "0x31,0xca")]')):
        if row.tag != "row":
            continue
        for cell in row.iter():
            if "id" in cell.attrib:
                known[cell.attrib["id"]] = cell.text
        values = [int(known[cell.attrib["ref"]] if "ref" in cell.attrib else cell.text) for cell in row if cell.tag in wanted]
        if tuple(values[:4]) == SWAP:
            found[values[4]] = values[6] * numer / denom / 1e9
        row.clear()
    os.remove(trace + ".xml")
    shutil.rmtree(trace)
    series = []
    for number in sorted(found):
        if not series or number - series[-1][-1][0] > 2000:
            series.append([])
        series[-1].append((number, found[number]))
    return series


def on_time(times, moment):
    index = bisect.bisect(times, moment)
    return any(abs(other - moment) < 1e-5 for other in times[max(0, index - 1):index + 1])


def built_in(series, drawn, last):
    for candidate in series:
        times = [time for _, time in candidate]
        if drawn and all(on_time(times, moment) for moment in drawn):
            return candidate
        if not drawn and last and 0 < candidate[0][0] - last[0] <= 125 * (times[0] - last[1]) + 5:
            return candidate
    raise SystemExit("no swaps of the built-in display in the trace: the trace event no longer means what this tool expects")


def measure(bench, bundle, backend, fling, runs, folder):
    environment = {"HOME": os.environ["HOME"], "TMPDIR": TEMP, "PATH": "/usr/bin:/bin", "LOOM_BACKEND": backend}
    if backend == "gpui":
        environment["LOOM_GPUI_BUNDLE"] = bundle
    app = subprocess.Popen([bench, "--present", fling, "--backend", backend, "--runs", str(runs)], env=environment,
                           stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    trace = os.path.join(folder, f"{backend}-{fling}.trace")
    try:
        line = ""
        while line != "ready\n":
            line = app.stderr.readline()
            if not line:
                raise SystemExit("the bench did not start")
            if line != "ready\n":
                print(line, end="")

        def begin():
            app.stdin.write("go\n")
            app.stdin.flush()

        record(trace, 6 * runs, app.pid, begin)
        return trace, json.loads(app.communicate(timeout=20)[0])
    finally:
        if app.poll() is None:
            app.kill()
            app.wait()


def intervals(times, runs):
    result = []
    for run in runs:
        inside = [time for time in times if run["start"] <= time <= run["end"]]
        result += [(after - before) * 1000 for before, after in zip(inside, inside[1:])]
    return result


def line(name, values):
    ordered = sorted(values)
    if not ordered:
        raise SystemExit(f"{name}: no presented frames")
    p50, p95, p99 = (ordered[min(len(ordered) - 1, int(len(ordered) * q))] for q in (0.5, 0.95, 0.99))
    late = sum(value > 9 for value in ordered)
    return f"{name:<44}{p50:>8.2f}{p95:>8.2f}{p99:>8.2f}{ordered[-1]:>9.2f}{late:>8}{len(ordered):>9}"


def main():
    parser = argparse.ArgumentParser(description="Intervals between presented frames of a chat list and a chat history on the built-in 120 Hz display")
    parser.add_argument("--bench", default=os.path.join(ROOT, ".build/bench/release/LoomLayoutBench"))
    parser.add_argument("--bundle", default=os.path.join(ROOT, "Devkit/gpui/target/LoomGPUI.bundle"))
    parser.add_argument("--runs", type=int, default=2)
    parser.add_argument("--trial", action="store_true", help="label the numbers as not final")
    options = parser.parse_args()
    began, load = time.time(), os.getloadavg()[0]
    print(f"{output('sysctl', '-n', 'hw.model')}, macOS {output('sw_vers', '-productVersion')} ({output('sw_vers', '-buildVersion')}), load {load:.1f}, {output('pmset', '-g', 'batt').splitlines()[0]}")
    if options.trial:
        print("TRIAL, NOT FINAL")
    print(f"{'ms between presented frames':<44}{'p50':>8}{'p95':>8}{'p99':>8}{'max':>9}{'> 9 ms':>8}{'samples':>9}")
    with tempfile.TemporaryDirectory(prefix="loom-present-") as folder:
        measured = [measure(options.bench, os.path.abspath(options.bundle), backend, fling, options.runs, folder) for backend, fling in CASES]
        with concurrent.futures.ProcessPoolExecutor(len(CASES)) as pool:
            traced = list(pool.map(swaps, [trace for trace, _ in measured]))
    last = None
    for (backend, fling), (_, report), series in zip(CASES, measured, traced):
        runs = report["runs"]
        if not all(run["visible"] and run["travelled"] > 100 for run in runs):
            raise SystemExit("a window was covered or did not scroll")
        drawn = sorted(time for run in runs for time in run["presented"] if time)
        swapped = built_in(series, drawn, last)
        last = swapped[-1]
        shown = [time for _, time in swapped]
        print(line(f"{backend} {fling}, display swaps", intervals(shown, runs)))
        if backend == "gpui":
            print(line(f"{backend} {fling}, MTLDrawable.presentedTime", intervals(drawn, runs)))
        for name in sorted({run["screen"] for run in runs}):
            print(line(f"    {name}", intervals(drawn or shown, [run for run in runs if run["screen"] == name])))
        dropped = sum(not time for run in runs for time in run["presented"])
        late, power = sum(run["lateEvents"] for run in runs), ", Low Power Mode" if report["lowPower"] else ""
        print(f"    display {report['display']}, built in, {report['refreshRate']} Hz{power}; {late} late input events, {dropped} drawables never shown")
    print(f"{time.time() - began:.0f} s")


if __name__ == "__main__":
    main()
