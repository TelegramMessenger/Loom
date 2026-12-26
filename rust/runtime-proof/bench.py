import argparse
import json
import os
from pathlib import Path
from statistics import median
import subprocess

from corpus import OUT, ROOT


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--recorder", type=Path, default=OUT / "swift/release/loom-runtime-record")
    parser.add_argument("--bundles", type=Path, default=OUT / "proof/bench")
    parser.add_argument("--prepared", action="store_true")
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
        pages = {"list": sources / "chatlist-live.loom", "game": ROOT / "Tests/Fixtures/demos/games/pebblemill.loom"}
        for key, page in pages.items():
            subprocess.run([args.recorder, "prepare", page, folder / key], check=True)

    samples = {}
    for _ in range(5):
        for page in ("list", "game"):
            rows = subprocess.check_output([args.recorder, "bench", folder / page], text=True)
            for row in rows.splitlines():
                _, op, duration, rss = row.split("\t")
                if page == "list" and op == "open default":
                    samples.setdefault("open page RSS (MiB)", []).append(int(rss) / 1048576)
                if page == "game" and op != "frame" or page == "list" and op not in ("open default", "update", "scrollIfPresent", "idle"):
                    continue
                samples.setdefault(page + " " + op + " (ms)", []).append(int(duration) / 1e6)
    if len(samples) != 6 or any(len(values) != 5 for values in samples.values()):
        raise ValueError("expected five observations for each of the six operations")
    for name, values in samples.items():
        print(f"{name}: {median(values):.4f} [{min(values):.4f}, {max(values):.4f}]")
    (folder / "samples.json").write_text(json.dumps(samples, indent=2) + "\n")


if __name__ == "__main__":
    main()
