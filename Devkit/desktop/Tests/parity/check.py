#!/usr/bin/env python3
import argparse
import hashlib
import json
import os
import pathlib
import re
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

HERE = pathlib.Path(__file__).resolve().parent
ALLOWED = 0.02


def documents(root):
    folders = [f for f in root.glob("packages/*/Sources/*/Loom") if "/packages/Loom/" not in str(f)]
    return {f.name[:-5]: f for folder in folders for f in folder.rglob("*.loom") if not f.name.endswith((".test.loom", ".mock.loom"))}


def own_theme(screen, scenario):
    data = screen.with_name(screen.name[:-5] + ".mock.json")
    if data.exists():
        file = json.loads(data.read_text())
        return (file.get("scenarios", {}).get(scenario) or {}).get("theme") or file.get("theme")
    blocks = screen.with_name(screen.name[:-5] + ".mock.loom")
    found = re.findall(r'^\s*theme\("(\w+)"\)', blocks.read_text(), re.M) if blocks.exists() else []
    return found[0] if found else None


def tool(work):
    source, binary = HERE / "compare.swift", work / "compare"
    if not binary.exists() or binary.stat().st_mtime < source.stat().st_mtime:
        subprocess.run(["swiftc", "-O", "-swift-version", "5", "-o", binary, source], check=True)
    return binary


def inputs(root, work):
    icons = work / "icons"
    icons.mkdir(parents=True, exist_ok=True)
    index = {}
    for file in (root / "tools/loom/theme/images").glob("*.png"):
        link = icons / file.name
        if not link.exists():
            link.symlink_to(file)
        index[file.stem] = {"file": file.name}
    (icons / "icons.json").write_text(json.dumps(index))
    raw = (root / "Telegram-Mac/en.lproj/Localizable.strings").read_bytes()
    text = raw.decode("utf-16" if raw[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8")
    strings = work / "Localizable.strings"
    strings.write_text(text, encoding="utf-8")
    return ["--prelude", str(root / "packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom"), "--icons", str(icons), "--strings", str(strings)]


def attempt(command, output, limit, environment=None):
    try:
        done = subprocess.run(command, capture_output=True, text=True, errors="replace", timeout=limit, env=environment)
    except subprocess.TimeoutExpired:
        return "timed out"
    if done.returncode or not pathlib.Path(output).exists():
        return ((done.stderr or done.stdout).strip().splitlines() or [f"exit {done.returncode}"])[-1][:240]
    return None


def main():
    parser = argparse.ArgumentParser(description="Draw Telegram screens with Core Animation and with LoomDesktop and compare the pictures.")
    parser.add_argument("telegram", type=pathlib.Path)
    parser.add_argument("--cli", required=True)
    parser.add_argument("--desktop", required=True)
    parser.add_argument("--work", type=pathlib.Path, required=True)
    parser.add_argument("--screens", nargs="*")
    parser.add_argument("--jobs", type=int, default=min(12, os.cpu_count() or 4))
    parser.add_argument("--theme", choices=["light", "dark"])
    parser.add_argument("--sheets", action="store_true")
    parser.add_argument("--glass", choices=["flat", "metal"], default="flat", help="compare without glass effects, or glass drawn by GPUI with Core Animation's Metal glass")
    options = parser.parse_args()
    root, work = options.telegram.resolve(), options.work.resolve()
    shots = work / "shots"
    shots.mkdir(parents=True, exist_ok=True)
    files = documents(root)
    names = options.screens or (root / "tools/arena/screens.txt").read_text().split()
    shared, binary = inputs(root, work), tool(work)
    cli = hashlib.sha256(pathlib.Path(options.cli).read_bytes()).hexdigest()[:12]
    metal = options.glass == "metal"
    references = work / f"reference-{cli}{'-metal' if metal else ''}"
    drawing = {**os.environ, "TG_LOOM_METAL_GLASS": "1" if metal else "0"}
    references.mkdir(exist_ok=True)
    started = time.time()

    def draw(job):
        name, theme = job
        screen, _, scenario = name.partition("@")
        file, picked = files[screen], ["--scenario", scenario] if scenario else []
        expected, actual = references / f"{name}.{theme}.png", shots / f"{name}.{theme}.png"
        if not expected.exists():
            part = expected.with_name("part." + expected.name)
            failed = attempt([options.cli, "shot", str(file), str(part), "--repo", str(root), *picked, *(["--dark"] if theme == "dark" else [])], part, 120, drawing)
            if failed:
                return {"name": f"{name}.{theme}", "error": "reference: " + failed}
            part.rename(expected)
        actual.unlink(missing_ok=True)
        look = str(root / "tools/loom/theme/themes.json") + (":Night" if "dark" in (theme, own_theme(file, scenario)) else ":Day")
        failed = attempt([options.desktop, str(file), *shared, *picked, "--theme", look, "--fixture", "--glass", "gpui" if metal else "flat", "--shot", str(actual)], actual, 60)
        return {"name": f"{name}.{theme}", "error": failed} if failed else (f"{name}.{theme}", expected, actual)

    jobs = [(name, theme) for name in names for theme in ([options.theme] if options.theme else ["light", "dark"])]
    with ThreadPoolExecutor(options.jobs) as pool:
        drawn = list(pool.map(draw, jobs))
        pairs = [d for d in drawn if isinstance(d, tuple)]
        lines = ["\t".join(map(str, [*p, *([shots / f"{p[0]}.sheet.png"] if options.sheets else [])])) for p in pairs]
        parts = [part for i in range(options.jobs) if (part := lines[i::options.jobs])]
        measured = [r for out in pool.map(lambda part: subprocess.run([binary], input="\n".join(part), capture_output=True, text=True, check=True).stdout, parts) for r in json.loads(out)]
    results = [d for d in drawn if isinstance(d, dict)] + measured
    results.sort(key=lambda r: (-r.get("far", 2), r["name"]))
    (work / "report.json").write_text(json.dumps(results, indent=1))
    failed = [r for r in results if "error" in r]
    passed = [r for r in measured if r.get("far", 1) <= ALLOWED]
    for r in results if options.screens else results[:40]:
        print(f"{r['name']}: {r['error']}" if "error" in r else f"{r['name']}: {r['far']:.2%} over 40, {r['near']:.2%} over 8, {r['tiles']} tiles, worst at {r['worst']}")
    print(f"{len(passed)} of {len(jobs)} within {ALLOWED:.0%}, {len(failed)} not compared, {time.time() - started:.0f} s")
    return 0 if len(passed) == len(jobs) else 1


if __name__ == "__main__":
    sys.exit(main())
