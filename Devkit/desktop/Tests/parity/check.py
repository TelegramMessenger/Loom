#!/usr/bin/env python3
import argparse
import hashlib
import json
import os
import pathlib
import platform
import re
import shutil
import subprocess
import sys
import tempfile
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


def cache_identity(root, cli, work, drawing):
    resources = root / "packages/LoomTelegram/Sources/LoomTelegram/Resources"
    layout = drawing.get("LOOM_LAYOUT_RESOURCES")
    if cli.name != "loomc-telegram" or any(drawing.get(key) for key in ("LOOM_PRELUDE_PATH", "LOOM_SKIN_SOURCE", "LOOM_GPUI_BUNDLE", "LOOM_GLASS_BUNDLE")):
        return None
    try:
        if not layout or pathlib.Path(layout).resolve(strict=True) != resources.resolve(strict=True):
            return None
        for required in ("prelude.loom", "TelegramLibraries.json"):
            path = resources / required
            if not path.is_file() or not path.resolve(strict=True).is_relative_to(root):
                return None
    except (OSError, RuntimeError):
        return None
    if sys.platform == "darwin":
        data = pathlib.Path.home() / "Library/Application Support"
    elif sys.platform == "linux":
        data = pathlib.Path(os.environ.get("XDG_DATA_HOME") or pathlib.Path.home() / ".local/share")
    else:
        return None
    if (data / "Telegram Loom Screens").exists():
        return None
    digest = hashlib.sha256()
    def field(value):
        data = os.fsencode(value)
        digest.update(len(data).to_bytes(8, "big"))
        digest.update(data)
    def file(path, boundary):
        actual = path.resolve(strict=True)
        if not actual.is_relative_to(boundary) or not path.is_file():
            raise ValueError(path)
        field(path)
        field(actual)
        content = hashlib.sha256()
        with path.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                content.update(chunk)
        digest.update(content.digest())
    def directory(path, boundary):
        field(path)
        if not path.exists():
            if path.is_symlink():
                raise ValueError(path)
            field("missing")
            return
        if not path.is_dir() or path.is_symlink() or work.is_relative_to(path.resolve()):
            raise ValueError(path)
        def walk_error(error):
            raise error
        for folder, dirs, names in os.walk(path, onerror=walk_error):
            folder = pathlib.Path(folder)
            dirs.sort()
            for name in dirs:
                if name in (".git", ".build", "__pycache__", "node_modules") or (folder / name).is_symlink():
                    raise ValueError(folder / name)
            for name in sorted(names):
                file(folder / name, boundary)
    try:
        field(root)
        field(platform.platform())
        field(drawing.get("TG_LOOM_METAL_GLASS", "0"))
        field(layout or "")
        for key in ("LOOM_SHOT_SYMBOLS", "LOOM_LOCALE", "LOOM_TIMEZONE", "LOOM_CLOCK_LOCALE", "LOOM_BACKEND", "LOOM_GLASS", "TG_LOOM_GLASS_BACKEND", "GPUI_RENDERER", "TG_LOOM_LAZY_GLASS", "TG_LOOM_SCROLL_MEDIA_ORDER", "TG_LOOM_LIST_OPS", "TG_LOOM_OFFMAIN_LIST_OPS", "LOOM_GPUI_TEXT", "LOOM_GPUI_SCENE", "LANG", "LC_ALL", "LC_TIME", "TZ"):
            field(key)
            field("present" if key in drawing else "absent")
            field(drawing.get(key, ""))
        for zone in time.tzname:
            field(zone)
        file(cli, cli.parent)
        for folder in sorted(root.glob("packages/*/Sources/*/Loom")):
            if root / "packages/Loom" not in folder.parents:
                directory(folder, root)
        directory(resources, root)
        directory(root / "tools/loom/theme", root)
        for optional in ("Telegram-Mac/en.lproj/Localizable.strings", "Telegram-Mac/LoomTheme.local.json"):
            path = root / optional
            if path.exists() or path.is_symlink():
                file(path, root)
            else:
                field(path)
                field("missing")
        for bundle in sorted(cli.parent.glob("Loom*")):
            if bundle.suffix in (".bundle", ".resources"):
                directory(bundle, cli.parent)
    except (OSError, ValueError, RuntimeError):
        return None
    return digest.hexdigest()


def rendered(path):
    return path.is_file() and not path.is_symlink() and path.stat().st_size > 0


def attempt(command, output, limit, environment=None):
    if output.exists() or output.is_symlink():
        raise ValueError(f"render output already exists: {output}")
    try:
        done = subprocess.run(command, capture_output=True, text=True, errors="replace", timeout=limit, env=environment)
    except subprocess.TimeoutExpired:
        return "timed out"
    if done.returncode or not rendered(output):
        return ((done.stderr or done.stdout).strip().splitlines() or [f"exit {done.returncode}; no fresh image"])[-1][:240]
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
    if shots.is_symlink():
        parser.error("shots must be a directory, not a symlink")
    files = documents(root)
    names = options.screens or (root / "tools/arena/screens.txt").read_text().split()
    binary = tool(work)
    cli_path = shutil.which(options.cli) if pathlib.Path(options.cli).name == options.cli else None
    cli = pathlib.Path(cli_path or options.cli).resolve(strict=True)
    metal = options.glass == "metal"
    drawing = {**os.environ, "TG_LOOM_METAL_GLASS": "1" if metal else "0"}
    identity = cache_identity(root, cli, work, drawing)
    if identity is None:
        print("Reference cache bypassed: set LOOM_LAYOUT_RESOURCES to the checkout prelude resources and use known local inputs for reuse", file=sys.stderr)
    started = time.time()

    with tempfile.TemporaryDirectory(prefix="parity-", dir=work) as temporary:
        scratch = pathlib.Path(temporary)
        shared = inputs(root, scratch)
        references = work / f"reference-v2-{identity}" if identity is not None else scratch / "references"
        references.mkdir(exist_ok=True)
        if references.is_symlink():
            raise ValueError("Reference cache must not be a symlink")

        def draw(job):
            name, theme = job
            screen, _, scenario = name.partition("@")
            file, picked = files[screen], ["--scenario", scenario] if scenario else []
            expected, actual = references / f"{name}.{theme}.png", shots / f"{name}.{theme}.png"
            stage = pathlib.Path(tempfile.mkdtemp(prefix="draw-", dir=scratch))
            pending = None
            if not rendered(expected):
                part = stage / "reference.png"
                failed = attempt([str(cli), "shot", str(file), str(part), "--repo", str(root), *picked, *(["--dark"] if theme == "dark" else [])], part, 120, drawing)
                if failed:
                    return {"name": f"{name}.{theme}", "error": "reference: " + failed}
                pending, expected = expected, part
            actual.unlink(missing_ok=True)
            look = str(root / "tools/loom/theme/themes.json") + (":Night" if "dark" in (theme, own_theme(file, scenario)) else ":Day")
            part = stage / "actual.png"
            failed = attempt([options.desktop, str(file), *shared, *picked, "--theme", look, "--fixture", "--glass", "gpui" if metal else "flat", "--shot", str(part)], part, 60)
            if failed:
                return {"name": f"{name}.{theme}", "error": failed}
            published = stage / "published.png"
            shutil.copyfile(part, published)
            published.replace(actual)
            return f"{name}.{theme}", expected, part, pending

        jobs = [(name, theme) for name in names for theme in ([options.theme] if options.theme else ["light", "dark"])]
        with ThreadPoolExecutor(options.jobs) as pool:
            drawn = list(pool.map(draw, jobs))
            pairs = [d for d in drawn if isinstance(d, tuple)]
            lines = ["\t".join(map(str, [*p[:3], *([shots / f"{p[0]}.sheet.png"] if options.sheets else [])])) for p in pairs]
            parts = [part for i in range(options.jobs) if (part := lines[i::options.jobs])]
            measured = [r for out in pool.map(lambda part: subprocess.run([binary], input="\n".join(part), capture_output=True, text=True, check=True).stdout, parts) for r in json.loads(out)]
        if identity is not None:
            if cache_identity(root, cli, work, drawing) != identity:
                error = "Render inputs changed during comparison; references not cached"
                (work / "report.json").write_text(json.dumps([{"name": f"{name}.{theme}", "error": error} for name, theme in jobs], indent=1))
                print(error, file=sys.stderr)
                return 1
            compared = {}
            for row in measured:
                compared.setdefault(row["name"], []).append(row)
            for name, reference, _, pending in pairs:
                rows = compared.get(name, [])
                if pending is not None and len(rows) == sum(pair[0] == name for pair in pairs) and all(
                    "error" not in row and type(row.get("far")) in (int, float) and 0 <= row["far"] <= 1 for row in rows
                ):
                    reference.replace(pending)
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
