import argparse
import base64
import os
from pathlib import Path
import statistics
import subprocess

crate = Path(__file__).resolve().parent
exe = ".exe" if os.name == "nt" else ""


def measure(command):
    lines = subprocess.check_output(command).splitlines()
    if len(lines) != int(command[-2]):
        raise ValueError("missing timing samples")
    times, checksums, sizes, cpu, rss = zip(*(map(int, line.split()) for line in lines))
    return statistics.median(cpu), statistics.median(times), checksums, sizes[0], max(rss)


def run(out, repeats, bridge):
    swift = out / ("swift" + exe)
    if bridge:
        candidate = [out / ("switched" + exe), "bench"]
    else:
        target = out / "target"
        subprocess.run(["cargo", "build", "--release", "--example", "bench", "-j", "6", "--target-dir", target],
                       cwd=crate, check=True)
        candidate = [target / "release/examples" / ("bench" + exe)]
    for line in subprocess.check_output([swift, "benchmarks"], cwd=crate.parents[1]).splitlines():
        name, data = line.split()
        (out / name.decode()).write_bytes(base64.b64decode(data))
    for name, small in [("loom_gradient", 16), ("loom_aurora", 8), ("loom_meshGradient", 4)]:
        sizes = [(0, 1500, 1), (256, 256, small), (1024, 768, 1)]
        if bridge:
            sizes = [(128, 96, 4), (256, 256, 1), (512, 384, 1)]
        for w, h, batch in sizes:
            args = [out / name, str(w), str(h), str(repeats), str(batch)]
            if bridge:
                args[-2] = "1"
                runs = [[], []]
                commands = [[swift, "bench", *args], [*candidate, *args]]
                for i in range(repeats):
                    for j in (i % 2, 1 - i % 2):
                        runs[j].append(measure(commands[j]))
                def medians(rows):
                    cpu, wall, sums, size, rss = zip(*rows)
                    return statistics.median(cpu), statistics.median(wall), sums, size[0], max(rss)
                (a, wa, left, sa, ma), (b, wb, right, sb, mb) = map(medians, runs)
            else:
                a, wa, left, sa, ma = measure([swift, "bench", *args])
                b, wb, right, sb, mb = measure([*candidate, *args])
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
    parser.add_argument("--bridge", action="store_true")
    args = parser.parse_args()
    if args.repeats < 1:
        parser.error("repeats must be positive")
    run(args.out.resolve(), args.repeats, args.bridge)
