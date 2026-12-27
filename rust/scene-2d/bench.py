import argparse
import statistics
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from bench_time import measure

parser = argparse.ArgumentParser(description="Five alternating Release runs on macOS and Linux after compare.py")
parser.add_argument("out", type=Path)
out = parser.parse_args().out.resolve()
programs = [out / "scene-swift", out / "target/release/examples/scene_compare"]
for count, moving, frames in [(10000, 100, 600), (2000, 2000, 600), (10000, 2000, 600), (0, 0, 20000)]:
    rows = [[], []]
    checksum = None
    for run in range(5):
        for index in [run % 2, 1 - run % 2]:
            output, _, peak = measure(programs[index], str(count), str(moving), str(frames))
            elapsed, total = map(int, output.split())
            if checksum is not None and checksum != total:
                raise SystemExit(f"{count}/{moving} checksum {total} differs from {checksum}")
            checksum = total
            rows[index].append((round(elapsed / frames / 1000, 3), round(peak / 1048576, 3)))
    print(count, moving, frames, checksum, flush=True)
    for name, runs in zip(["Swift", "Rust"], rows):
        print(name, "us/frame and peak MiB", runs, "medians", tuple(map(statistics.median, zip(*runs))), flush=True)
