import argparse
import json
from pathlib import Path
import platform
import statistics
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from bench_time import measure_bytes


def measure(swift, rust, destination, args, runs, stream=None):
    programs = dict(swift=swift, rust=rust)
    observations = {name: [] for name in programs}
    reference = None
    env = {"SWIFT_DETERMINISTIC_HASHING": "1"}
    for i in range(runs):
        for name in list(programs)[::1 if i % 2 == 0 else -1]:
            stdout, stderr, elapsed, rss = measure_bytes(programs[name], *args, stream=stream, env=env)
            output = (stdout, stderr)
            if reference is None:
                reference = output
            if reference != output:
                raise RuntimeError(f"transcript mismatch, {name} run {i + 1}")
            observations[name].append([float(elapsed), rss])
    result = dict(args=args, output_bytes=len(reference[0]), platform=f"{platform.system()} {platform.machine()}",
                  columns=["wall_s", "maximum_rss_bytes"], **observations)
    if stream is not None:
        result["input_bytes"] = len(stream)
    Path(destination).write_text(json.dumps(result, indent=2) + "\n")
    print({name: [statistics.median(column) for column in zip(*values)] for name, values in observations.items()})


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--runs", type=int, default=7)
    parser.add_argument("swift")
    parser.add_argument("rust")
    parser.add_argument("destination")
    parser.add_argument("args", nargs=argparse.REMAINDER)
    measure(**vars(parser.parse_args()))
