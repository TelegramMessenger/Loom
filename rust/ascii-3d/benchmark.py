import argparse
import os
from pathlib import Path
from statistics import median
import subprocess

from compare import crate, reference


def measure(binary, dims, mode, dest):
    result = subprocess.run(
        [binary, *map(str, dims), mode, dest, dest.parent / "alpha", "--benchmark"],
        capture_output=True, encoding="utf-8", check=True,
    )
    analysis, drawing, peak, checksum = map(int, result.stdout.split())
    return analysis / 1e6, drawing / 1e6, peak, checksum


def main():
    parser = argparse.ArgumentParser(description="Compare Swift and Rust ASCII analysis and drawing on Linux")
    parser.add_argument("out", type=Path)
    parser.add_argument("--runs", type=int, default=9)
    parser.add_argument("--noise", action="store_true")
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("invalid run count")
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    mode = "noise" if args.noise else "scene"
    swift = reference(out)
    env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"))
    subprocess.run(["cargo", "build", "--release", "--example", "benchmark", "-j", "4"], cwd=crate, env=env, check=True)
    rust = out / "target/release/examples" / ("benchmark.exe" if os.name == "nt" else "benchmark")
    print("raster grid Swift_ms Rust_ms ratio Swift_draw_ms Rust_draw_ms ratio Swift_KiB Rust_KiB", flush=True)
    for w, h in [(800, 600), (1920, 1080)]:
        for cols, rows in [(80, 24), (160, 48), (320, 100)]:
            samples = {swift: [], rust: []}
            for run in range(args.runs):
                for binary in ([swift, rust] if run % 2 == 0 else [rust, swift]):
                    dest = out / (binary.name + ".cells")
                    samples[binary].append(measure(binary, (w, h, cols, rows), mode, dest))
                for suffix, size in [(".cells", 8), (".cells.rgba", 6 * 10 * 4)]:
                    a, b = [(out / (binary.name + suffix)).read_bytes() for binary in samples]
                    if a != b or len(a) != cols * rows * size:
                        raise RuntimeError(f"{suffix} mismatch for {w}x{h} to {cols}x{rows}")
                if samples[swift][-1][3] != samples[rust][-1][3]:
                    raise RuntimeError("checksum mismatch")
            (s, sd, sr, _), (r, rd, rr, _) = [map(median, zip(*series)) for series in samples.values()]
            print(f"{w}x{h} {cols}x{rows} {s:.3f} {r:.3f} {s/r:.2f} "
                  f"{sd:.3f} {rd:.3f} {sd/rd:.2f} {sr} {rr}", flush=True)


if __name__ == "__main__":
    main()
