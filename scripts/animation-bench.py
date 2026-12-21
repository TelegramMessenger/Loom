#!/usr/bin/env python3
import argparse
import json
import math
import subprocess
from statistics import median


MODES = ("apple", "loom")
METRICS = ("setup_us", "first_frame_us", "median_us", "p95_us", "cpu_us_per_frame",
           "peak_rss_bytes", "wall_us_per_frame")


def run(executable, mode, layers, fps):
    args = ["animation", mode, str(layers), str(fps)]
    case = " ".join(args)
    try:
        data = json.loads(subprocess.check_output([executable, *args]))
    except (OSError, subprocess.CalledProcessError, ValueError) as error:
        raise SystemExit(f"{case} failed ({error})") from error

    expected = {"mode": mode, "layers": layers, "fps": fps,
                "frames": fps + 1 if mode == "verify" else fps}
    if not isinstance(data, dict) or any(
        type(data.get(k)) is not type(v) or data[k] != v for k, v in expected.items()
    ):
        raise SystemExit(f"{case} returned invalid metadata")
    if type(data.get("device")) is not int:
        raise SystemExit(f"{case} returned no Metal device identifier")
    if mode == "verify":
        delta, pixels = data.get("max_delta"), data.get("differing_pixels")
        if (type(delta) is not int or delta not in (0, 1) or type(pixels) is not int
                or not 0 <= pixels <= 512 * 512 * (fps + 1) or bool(delta) != bool(pixels)):
            raise SystemExit(f"{case} returned invalid parity results")
    else:
        for key in METRICS:
            value = data.get(key)
            if type(value) not in (int, float) or not 0 < value <= 2**63 or not math.isfinite(value):
                raise SystemExit(f"{case} returned invalid {key}")
        if type(data["peak_rss_bytes"]) is not int or data["p95_us"] < data["median_us"]:
            raise SystemExit(f"{case} returned inconsistent measurements")
    return data


def scenario(executable, layers, fps, pairs):
    verification = run(executable, "verify", layers, fps)
    trials = []
    for index in range(pairs):
        order = MODES if index % 2 == 0 else MODES[::-1]
        trials.append({"order": order, **{m: run(executable, m, layers, fps) for m in order}})
    for trial in trials:
        if any(trial[m].pop("device") != verification["device"] for m in MODES):
            raise SystemExit("Metal device changed during timing")
    medians = {
        mode: {k: median(t[mode][k] for t in trials) for k in METRICS}
        for mode in MODES
    }
    deltas = {
        k: median((t["loom"][k] / t["apple"][k] - 1) * 100 for t in trials)
        for k in METRICS
    }
    return {"layers": layers, "fps": fps, "verification": verification,
            "trials": trials, "medians": medians, "median_delta_pct": deltas}


def main():
    parser = argparse.ArgumentParser(description="Compare paired Apple and Loom animation runs.")
    parser.add_argument("executable")
    parser.add_argument("--pairs", type=int, default=10)
    args = parser.parse_args()
    if args.pairs < 2 or args.pairs % 2:
        parser.error("--pairs must be even and at least 2")
    scenarios = [scenario(args.executable, layers, fps, args.pairs)
                 for layers in (1, 64) for fps in (60, 120)]
    if len({s["verification"].pop("device") for s in scenarios}) != 1:
        raise SystemExit("Metal device changed between scenarios")
    print(json.dumps({"pairs": args.pairs, "same_device": True, "scenarios": scenarios}, allow_nan=False))


if __name__ == "__main__":
    main()
