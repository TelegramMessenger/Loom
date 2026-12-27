import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from bench_time import measure

out = Path(sys.argv[1]).resolve()
binaries = {"Swift": out / "swift-drawing", "Rust": out / "rust/release/examples/swipe_drawing"}
digest = None
for trial in range(5):
    for engine in (["Swift", "Rust"] if trial % 2 == 0 else ["Rust", "Swift"]):
        output, seconds, rss = measure(binaries[engine], "--bench")
        if digest is None:
            digest = output
        if digest != output:
            sys.exit(f"benchmark checksum differs on {engine} trial {trial+1}")
        print(trial + 1, engine, seconds, rss, flush=True)
