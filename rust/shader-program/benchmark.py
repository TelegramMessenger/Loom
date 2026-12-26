import argparse
import base64
from pathlib import Path
import statistics
import subprocess

crate = Path(__file__).resolve().parent


def measure(command):
    lines = subprocess.check_output(command).splitlines()
    if len(lines) != int(command[-2]):
        raise ValueError("missing timing samples")
    times, checksums, sizes, cpu, rss = zip(*(map(int, line.split()) for line in lines))
    return statistics.median(cpu), statistics.median(times), checksums, sizes[0], max(rss)


def run(out, repeats):
    swift = out / "swift"
    rust = crate.parent / "target/release/examples/bench"
    subprocess.run(["cargo", "build", "--release", "--example", "bench", "-j", "8"], cwd=crate, check=True)
    for line in subprocess.check_output([swift, "benchmarks"], cwd=crate.parents[1]).splitlines():
        name, data = line.split()
        (out / name.decode()).write_bytes(base64.b64decode(data))
    for name, small in [("loom_gradient", 16), ("loom_aurora", 8), ("loom_meshGradient", 4)]:
        for w, h, batch in [(0, 1500, 1), (256, 256, small), (1024, 768, 1)]:
            args = [out / name, str(w), str(h), str(repeats), str(batch)]
            a, wa, left, sa, ma = measure([swift, "bench", *args])
            b, wb, right, sb, mb = measure([rust, *args])
            if left != right:
                raise ValueError((name, w, left, right))
            divisor = batch * (h * 1000 if not w else 1e6)
            print(name, f"{w}x{h}" if w else "decode", f"{a/divisor:.3f}", f"{b/divisor:.3f}", f"{a/b:.2f}x",
                  "wall", round(wa/divisor, 3), round(wb/divisor, 3), "register bytes", sa, sb,
                  "peak RSS", ma, mb, "batch", batch, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--repeats", type=int, default=9)
    args = parser.parse_args()
    if args.repeats < 1:
        parser.error("repeats must be positive")
    run(args.out.resolve(), args.repeats)
