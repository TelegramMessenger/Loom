import argparse
from collections import Counter
import json
import os
from pathlib import Path
import random
import shutil
import subprocess
import tempfile
import time

from compare import compare, reference


def expression(rng, depth):
    if depth == 0 or rng.randrange(4) == 0:
        return rng.choice(["n", "1", "0", "17", "-3", "1.25", "8192", "count(rows)"])
    left = expression(rng, depth - 1)
    if rng.randrange(4) == 0:
        return f"abs({left})"
    right = expression(rng, depth - 1)
    return rng.choice([f"({left} + {right})", f"({left} * {right})", f"({left} - {right})",
                       f"max({left}, {right})", f"(n > 2 ? {left} : {right})"])


def program(rng):
    value = expression(rng, rng.randrange(1, 5))
    rows = ", ".join(str(rng.randint(-100, 100)) for _ in range(rng.randrange(10)))
    initial = rng.randrange(32)
    view = rng.choice([f"Text(str({value}))", f"if n > 0 {{ Text(str({value})) }} else {{ Text(\"zero\") }}",
                       f"for row in rows {{ Text(str(row + {value})) }}",
                       f'Text("x").onTap {{ n = {value} }}', f"Rect().padding({value})"])
    return f"state rows = [{rows}]\nstate n = {initial}\nVStack {{\n    {view}\n}}\n"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swift", required=True, type=Path)
    parser.add_argument("--rust", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--seed", type=int, default=0)
    parser.add_argument("--seconds", type=int, default=3600)
    args = parser.parse_args()
    if args.seconds < 1:
        parser.error("--seconds must be positive")
    args.out.mkdir()
    rng = random.Random(args.seed)
    totals = Counter()
    start = time.monotonic()
    with tempfile.TemporaryDirectory(dir=args.out) as temporary:
        root = Path(temporary)
        while time.monotonic() - start < args.seconds:
            swift, rust = root / "swift", root / "rust"
            paths = [root / f"{i}.loom" for i in range(32)]
            for path in paths:
                path.write_text(program(rng), encoding="utf-8")
            reference(args.swift, swift, paths, False, True)
            subprocess.run([args.rust, rust, "-", "-"], check=True, timeout=120,
                           input="".join(f"{p}\n" for p in paths).encode(), env=dict(os.environ, LOOM_DUMP="1"))
            result = compare(swift, rust, paths, True)
            for failure in result["failures"]:
                index = failure["index"]
                case = totals["inputs"] + index
                if totals["differences"] < 32:
                    folder = args.out / f"case-{case}"
                    folder.mkdir()
                    shutil.copyfile(paths[index], folder / "input.loom")
                    for side in (swift, rust):
                        for artifact in side.glob(f"{index}.*"):
                            shutil.copyfile(artifact, folder / (side.name + artifact.suffix))
                totals["differences"] += 1
            totals["inputs"] += len(paths)
            totals["same_bytes"] += result["same_bytes"]
            totals["identical_errors"] += result["identical_errors"]
            progress = dict(totals, seed=args.seed, seconds=round(time.monotonic() - start, 2))
            (args.out / "progress.tmp").write_text(json.dumps(progress) + "\n")
            (args.out / "progress.tmp").replace(args.out / "progress.json")
            shutil.rmtree(swift)
            shutil.rmtree(rust)
    print(json.dumps(progress))
    return int(totals["differences"] != 0)


if __name__ == "__main__":
    raise SystemExit(main())
