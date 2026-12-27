import argparse
import os
import random
import re
import struct
import subprocess
from array import array
from itertools import chain
from pathlib import Path
from tempfile import TemporaryFile

from swift_clock import build_swift_clock

parser = argparse.ArgumentParser(description="Compare Rust and Swift animation clock results by the bits of every number.")
parser.add_argument("out", type=Path, help="directory for build products and the Swift reference driver")
parser.add_argument("--random", type=int, default=100_000, help="random cases per kind")
parser.add_argument("--grouped", type=int, default=300_000, help="timeline cases whose commits hold several changes with one identical timing")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
swift_program = build_swift_clock(out, "reference.swift", "swift-reference")
rust_program = out / "target" / "release" / "examples" / "compare"
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--offline", "-j", "6", "--manifest-path", crate / "Cargo.toml", "--example", "compare"],
               env=env, check=True)

rng = random.Random(3962)
SPECIAL = [0.0, -0.0, 1.0, -1.0, 0.5, 2.0, 0.25, 1e-300, -1e-300, 1e300, -1e300, 5e-324, float("inf"), float("-inf"), float("nan"),
           3600.0, 3601.0, 10000.0, 0.05, 0.001, 0.0001, 4.0, 0.1, 0.997, 0.42, 0.58, 1e-9, 1 - 1e-12, 1e-12, 9007199254740992.0, 9007199254740993.0]


def hexbits(value):
    return "%016x" % struct.unpack("<Q", struct.pack("<d", value))[0]


def wild():
    pick = rng.random()
    if pick < 0.12:
        return rng.choice(SPECIAL)
    if pick < 0.14:
        return struct.unpack("<d", struct.pack("<Q", rng.getrandbits(64)))[0]
    return None


def number(low, high):
    value = wild()
    return value if value is not None else rng.uniform(low, high)


def tame(low, high):
    return rng.uniform(low, high) if rng.random() < 0.9 else number(low, high)


def numbers(values):
    return " ".join([str(len(values))] + [hexbits(v) for v in values])


def elapsed_list(horizon, count=None):
    count = count if count is not None else rng.randint(0, 12)
    return [tame(-0.2 * horizon, 1.4 * horizon) for _ in range(count)]


NAMES = ["linear", "easeIn", "easeOut", "easeInOut", "default", "", "ease", "Linear", "xyz", "easeinout"]


def case_timing():
    duration = tame(-0.5, 3) if rng.random() < 0.9 else number(-1, 3)
    delay = tame(0, 1) if rng.random() < 0.85 else number(-1, 3)
    kind = rng.randrange(3)
    if kind == 0:
        head = "s " + rng.choice(NAMES)
    elif kind == 1:
        spring_duration = rng.choice([0.0, 0.0, 0.0, tame(0, 3), number(-1, 3)])
        head = "p " + " ".join(hexbits(v) for v in (tame(-1, 12) if rng.random() < 0.95 else number(-1, 5), tame(-10, 600) if rng.random() < 0.95 else number(-1, 5),
                                                    tame(-5, 60) if rng.random() < 0.95 else number(-1, 5), spring_duration))
    else:
        head = "b " + " ".join(hexbits(v) for v in (tame(-0.2, 1.2), tame(-1, 2), tame(-0.2, 1.2), tame(-1, 2)))
    horizon = abs(duration) + abs(delay) if duration == duration and abs(duration) < 1e6 else 3
    return f"timing {head} {hexbits(duration)} {hexbits(delay)} {numbers(elapsed_list(horizon if horizon == horizon and horizon < 1e6 else 3))}"


def case_spring():
    return f"spring {hexbits(tame(-1, 12))} {hexbits(tame(-2, 2))} {hexbits(tame(-1, 2))} {numbers(elapsed_list(3))}"


def case_bezier():
    points = [tame(-0.2, 1.2), tame(-2, 3), tame(-0.2, 1.2), tame(-2, 3)]
    return "bezier " + " ".join(hexbits(v) for v in points) + " " + numbers([tame(-0.1, 1.1) for _ in range(rng.randint(1, 12))])


def case_settling():
    return "settling " + " ".join(hexbits(tame(-1, 500) if i else tame(-1, 20)) for i in range(3))


def case_residual():
    return "residual " + " ".join(hexbits(v) for v in (tame(0, 60), tame(-0.5, 3), tame(0, 500), tame(-20, 20))) + " " + numbers([tame(-1, 6) for _ in range(rng.randint(1, 10))])


def case_track():
    curve = rng.choice("loe")
    repeats = rng.choice("01")
    duration = tame(0, 4) if rng.random() < 0.9 else number(-1, 4)
    if rng.random() < 0.4:
        values = "t " + hexbits(tame(-100, 100)) + " " + hexbits(tame(-100, 100))
    else:
        count = rng.randint(0, 9)
        if count >= 2 and rng.random() < 0.85:
            ats = sorted(rng.sample(range(1, 999), count - 2))
            ats = [0.0] + [a / 1000 for a in ats] + [1.0]
        else:
            ats = [tame(-0.5, 1.5) for _ in range(count)]
        values = " ".join(["k", str(count)] + [hexbits(a) + " " + hexbits(tame(-50, 50) if rng.random() < 0.97 else number(-1, 1)) for a in ats])
    return f"track {curve} {repeats} {hexbits(duration)} {values} {numbers([tame(-1, 12) for _ in range(rng.randint(0, 10))])}"


def case_stroke():
    count = rng.randint(1, 9)
    if rng.random() < 0.9 and count >= 2:
        middle = sorted(rng.sample(range(1, 999), count - 2))
        times = [0.0] + [m / 1000 for m in middle] + [1.0]
    else:
        times = [tame(-0.5, 1.5) for _ in range(count)]
    values = [tame(-50, 50) if rng.random() < 0.95 else number(-1, 1) for _ in range(count if rng.random() < 0.97 else count + 1)]
    segments = []
    for _ in range(max(0, len(times) - 1) if rng.random() < 0.97 else len(times)):
        kind = rng.choice("hlliobbc")
        if kind == "c":
            segments.append("c " + " ".join(hexbits(v) for v in (tame(-0.2, 1.2), tame(-3, 3), tame(-0.2, 1.2), tame(-3, 3))))
        else:
            segments.append(kind)
    return f"stroke {numbers(times)} {numbers(values)} {len(segments)} {' '.join(segments)} {numbers([tame(-0.2, 1.2) for _ in range(rng.randint(0, 10))])}".replace("  ", " ")


def single(value):
    return "%08x" % struct.unpack("<I", struct.pack("<f", value))[0]


def wild_single():
    pick = rng.random()
    if pick < 0.1:
        return struct.unpack("<f", struct.pack("<I", rng.choice([0, 0x80000000, 0x7F800000, 0xFF800000, 0x7FC00000, 0x7F7FFFFF, 0x00000001, rng.getrandbits(32)])))[0]
    return None


def rate(low=0, high=300):
    value = wild_single()
    return value if value is not None else rng.choice([24.0, 30.0, 48.0, 60.0, 75.0, 80.0, 90.0, 120.0, 144.0, 165.0, 240.0, rng.uniform(low, high)])


def case_pacer():
    ops = []
    time = rng.choice([0.0, 1.0, 100.0, 12345.678])
    period = rng.choice([1 / 60, 1 / 120, 1 / 30, 1 / 144, rng.uniform(0.002, 0.05)])
    native = rng.choice([period, 1 / 120, 1 / 60, rng.uniform(0.002, 0.05)])
    load = rng.uniform(0.1, 0.7)
    for _ in range(rng.randint(5, 220)):
        if rng.random() < 0.02:
            load = rng.uniform(0.05, 1.8)
        if rng.random() < 0.01:
            period = rng.choice([1 / 60, 1 / 120, 1 / 30])
        gap = period * (rng.choice([1, 1, 1, 1, 2, 3, 20]) if rng.random() < 0.9 else rng.uniform(0, 60))
        time += gap
        work = period * load * rng.uniform(0.5, 1.5)
        end = time + rng.choice([0.0, work, work, period * 2, period * rng.uniform(0, 3)])
        values = [time, period, end, work, native]
        if rng.random() < 0.01:
            values[rng.randrange(5)] = number(-1, 1)
        pick = rng.random()
        if pick < 0.03:
            ops.append("r " + hexbits(time + rng.choice([0.0, 0.5, 1.0, 1.5, 5.0, -2.0])))
        elif pick < 0.05:
            ops.append("g " + hexbits(period * rng.uniform(0, 8)) + " " + hexbits(native))
        else:
            ops.append("f " + " ".join(hexbits(v) for v in values))
    return f"pacer {len(ops)} " + " ".join(ops)


SETTINGS = ["auto", "AUTO", "native", "Max", "max", "60", "30.5", "119.99", "120", "121", "1e2", "1E2", "1e3", "0", "-1", "-0", "+60", "6e1", ".5", "5.", "1_0", "", " ", "inf", "nan", "infinity", "-inf",
            "60 ", " 60", "6 0", "0x", "abc", "1e", "e1", "1e-5", "1e+2", "99999999999999999999", "1e400", "4.9e-324", "\u00df", "\u0130", "\u0661\u0662", "native ", "fixed", "NaN", "Infinity"]


def case_policy():
    kind = rng.choice(["pref", "period", "fps", "bench", "top", "div", "paced", "pace", "timer", "mode"])
    flag = lambda: rng.choice("01")
    def optional():
        value = rng.choice([None, rate(), rate()])
        return "n" if value is None else "s " + single(value)
    if kind == "pref":
        return f"policy pref {flag()} {optional().replace('s ', 's ')} {single(rate())} {single(rate())} {flag()}"
    if kind == "period":
        return "policy period " + hexbits(tame(-0.01, 0.2) if rng.random() < 0.8 else number(-1, 1))
    if kind == "fps":
        return f"policy fps {hexbits(tame(-10, 300) if rng.random() < 0.8 else number(-1, 300))} {flag()}"
    if kind == "bench":
        return f"policy bench {rng.choice([-5, 0, 1, 2, 60, 239, 240, 241, 10 ** 6, -(10 ** 12), 2 ** 62])}"
    if kind == "top":
        return f"policy top {single(rate())} {single(rate())}"
    if kind == "div":
        fixed = rng.choice(["n", "n", "1", "2", "3", "5", "0", "-1", "7"])
        return f"policy div {single(rate())} {single(rate())} {fixed} {flag()} {rng.choice([1, 2, 3, 4, 5, 0])}"
    if kind == "paced":
        return f"policy paced {rng.choice([-1, 0, 1, 2, 3, 4, 5, 6, 100])} {single(rate())} {single(rate())}"
    if kind == "pace":
        return f"policy pace {flag()} {single(rate())} {single(rate())} {single(rate())} {single(rate())}"
    if kind == "timer":
        return f"policy timer {flag()} {single(rate())} {single(rate())} {optional()}"
    setting = rng.choice(SETTINGS) if rng.random() < 0.6 else rng.choice(["", str(rng.randint(-5, 400)), "%.3f" % rng.uniform(0, 300), "%de%d" % (rng.randint(1, 9), rng.randint(-3, 3))])
    setting = setting.encode().decode("unicode_escape").encode("utf-8") if "\\u" in setting else setting.encode()
    return f"policy mode {setting.hex()} {hexbits(tame(0, 300) if rng.random() < 0.8 else number(-1, 300))}"


def timing_token():
    pick = rng.random()
    duration = tame(0.05, 3) if rng.random() < 0.93 else number(-1, 3)
    delay = tame(0, 1) if rng.random() < 0.9 else number(-1, 2)
    if pick < 0.15:
        return "n"
    if pick < 0.5:
        return f"s {rng.choice(NAMES)} {hexbits(duration)} {hexbits(delay)}"
    if pick < 0.65:
        return "p " + " ".join(hexbits(v) for v in (tame(0.5, 3), tame(20, 400), tame(2, 40), rng.choice([0.0, 0.0, tame(0, 2)]))) + f" {hexbits(duration)} {hexbits(delay)}"
    if pick < 0.8:
        return "b " + " ".join(hexbits(v) for v in (tame(-0.1, 1.1), tame(-1, 2), tame(-0.1, 1.1), tame(-1, 2))) + f" {hexbits(duration)} {hexbits(delay)}"
    return f"f {hexbits(tame(0.1, 3))} {hexbits(tame(-0.5, 0.9))} {hexbits(delay)}"


def change_token(layers, timing=None, layer=None, prop=None):
    layer = rng.randrange(layers) if layer is None else layer
    prop = rng.choice("xyo") if prop is None else prop
    destination = tame(-300, 300) if prop != "o" else tame(-0.5, 1.5)
    if rng.random() < 0.03:
        destination = number(-1, 1)
    count = rng.choice([0, 0, 0, 0, 1, 3, 8, 20])
    times = sorted(rng.sample(range(1, 999), count)) if count else []
    frames = [(t / 1000, tame(-50, 50)) for t in times]
    if frames and rng.random() < 0.05:
        frames[rng.randrange(len(frames))] = (tame(-0.5, 1.5), tame(-50, 50))
    if frames and rng.random() < 0.03:
        frames.append((rng.choice([0.0, 1.0, 0.5, float("nan")]), 1.0))
    flat = " ".join(hexbits(a) + " " + hexbits(b) for a, b in frames)
    segments = "n"
    if rng.random() < 0.5 or frames:
        total = len(frames) + 1 if rng.random() < 0.95 else rng.randint(0, 4)
        if rng.random() < 0.6 or frames:
            parts = [rng.choice(["h", "l", "l", "i", "o", "b", "c " + " ".join(hexbits(v) for v in (tame(-0.1, 1.1), tame(-2, 2), tame(-0.1, 1.1), tame(-2, 2)))]) for _ in range(total)]
            segments = " ".join([str(total)] + parts)
    token = "n" if rng.random() < 0.3 else str(rng.randrange(1000))
    return " ".join(filter(None, [str(layer), prop, hexbits(destination), timing or timing_token(), str(len(frames)), flat, segments, token]))


def case_timeline():
    layers = rng.randint(1, 4)
    initial = " ".join(hexbits(tame(-100, 100) if rng.random() < 0.95 else number(-1, 1)) for _ in range(layers * 3))
    ops = []
    time = rng.choice([0.0, 5.0, 100.0])
    for _ in range(rng.randint(2, 28)):
        pick = rng.random()
        time += rng.choice([0.0, 0.016, 0.05, 0.3, 0.8, 2.0, 6.0]) if rng.random() < 0.95 else rng.choice([-1.0, float("nan"), float("inf"), -float("inf")])
        if pick < 0.5:
            ops.append("a " + hexbits(time))
        elif pick < 0.55:
            ops.append("r " + str(rng.randrange(layers)))
        else:
            changes = [change_token(layers) for _ in range(rng.choice([0, 1, 1, 2, 3, 6]))]
            ops.append(" ".join(["c", hexbits(time), str(len(changes))] + changes))
    return f"timeline {layers} {initial} {len(ops)} " + " ".join(ops)


def playing_timing():
    while True:
        token = timing_token()
        if token != "n":
            return token


def case_groups():
    layers = rng.randint(3, 10)
    initial = " ".join(hexbits(tame(-100, 100)) for _ in range(layers * 3))
    ops, time = [], rng.choice([0.0, 5.0])
    slots = [(layer, prop) for layer in range(layers) for prop in "xyo"]
    shared = [playing_timing() for _ in range(rng.randint(1, 3))]
    for _ in range(rng.randint(3, 16)):
        pick = rng.random()
        time += rng.choice([0.0, 0.016, 0.05, 0.3, 0.8, 2.0, 6.0])
        if pick < 0.4:
            ops.append("a " + hexbits(time))
        elif pick < 0.5:
            ops.append("r " + str(rng.randrange(layers)))
        else:
            timing = rng.choice(shared)
            members = rng.sample(slots, rng.randint(1, min(len(slots), 12)))
            changes = [change_token(layers, rng.choice([timing, timing, timing, playing_timing()]), layer, prop) for layer, prop in members]
            ops.append(" ".join(["c", hexbits(time), str(len(changes))] + changes))
    return f"timeline {layers} {initial} {len(ops)} " + " ".join(ops)


# Swift keeps subscribers in a Dictionary whose order changes from run to run; the earliest of several next-tick times is
# the same in every order unless a time is NaN, and which of a NaN and a number comes out then depends on that order.
# So a NaN or infinite time is delivered only to a registry that has one subscriber and never gets another.
def case_registry():
    ops, count, poisoned, grows = [], 0, False, False
    time = rng.choice([0.0, 10.0, 1000.0])
    for _ in range(rng.randint(3, 40)):
        pick = rng.random()
        if (pick < 0.3 or count == 0) and not poisoned:
            effect = rng.choice(["n", "n", "n", "r", "t", "p", "a"])
            argument = {"n": 0.0, "r": float(rng.randrange(max(1, count + 2))), "t": rng.choice([time, float("nan"), time - 1]), "p": tame(0, 0.1), "a": rng.choice([0.0, 30.0, 60.0, 120.0])}[effect]
            fps = rng.choice([0.0, 30.0, 60.0, 90.0, 120.0, 144.0, 1.0, tame(1, 200)]) if rng.random() < 0.95 else number(-1, 100)
            initial = "n" if rng.random() < 0.5 else hexbits(time - rng.choice([0.0, 0.005, 0.01, 1.0]))
            ops.append(f"add {hexbits(fps)} {rng.choice('01')} {initial} {effect} {hexbits(argument)}")
            count += 1
            grows = grows or effect == "a"
        elif pick < 0.4:
            ops.append(f"remove {rng.randrange(count + 1)}")
        elif pick < 0.46:
            ops.append("reset " + rng.choice(["n", hexbits(time)]))
        elif pick < 0.52:
            ops.append("pause " + hexbits(tame(0, 0.2)))
        else:
            if not poisoned and count == 1 and not grows and rng.random() < 0.05:
                time, poisoned = rng.choice([float("nan"), float("inf")]), True
            else:
                time += rng.choice([0.0, 0.004, 0.008333333333333333, 0.016666666666666666, 0.05, 0.5, -1.0])
            ops.append("deliver " + hexbits(time))
    return f"registry {len(ops)} " + " ".join(ops)


CASES = [case_timing, case_spring, case_bezier, case_settling, case_residual, case_track, case_stroke, case_pacer, case_policy, case_timeline, case_registry]
BATCH_SIZE = 4096


def run(program: Path, inputs: list[str]) -> subprocess.CompletedProcess[bytes]:
    return subprocess.run([program], input=("\n".join(inputs) + "\n").encode("ascii"), capture_output=True, check=False)


# A NaN keeps the sign and payload of whichever operand the machine code reads first, and that order is the compiler's choice. No program can tell two NaNs apart, so all NaNs count as one here; every other bit is compared.
def canonical(line):
    def tokens(match):
        bits = int(match.group(0), 16)
        return "nan" if (bits >> 52) & 0x7FF == 0x7FF and bits & ((1 << 52) - 1) else match.group(0)
    line = re.sub(r"\b[0-9a-f]{16}\b", tokens, line)
    return re.sub(r"\b[0-9a-f]{8}\b", lambda m: "nan" if (int(m.group(0), 16) >> 23) & 0xFF == 0xFF and int(m.group(0), 16) & 0x7FFFFF else m.group(0), line)


def compare_batch(lines: list[str], differences: int) -> tuple[int, int, int, int]:
    swift_run = run(swift_program, lines)
    if swift_run.returncode:
        low, high = 0, len(lines)
        while high - low > 1:
            middle = (low + high) // 2
            if run(swift_program, lines[low:middle]).returncode:
                high = middle
            else:
                low = middle
        stderr = swift_run.stderr.decode("utf-8", errors="replace")
        details = f"Swift stopped (exit {swift_run.returncode}): {stderr}"
        if run(swift_program, lines[low:high]).returncode == swift_run.returncode:
            raise SystemExit(f"Swift stopped on: {lines[low]}\n{details}")
        raise SystemExit(details)
    rust_run = run(rust_program, lines)
    if rust_run.returncode:
        raise SystemExit(f"Rust stopped: {rust_run.stderr[:300].decode('utf-8', errors='replace')}")
    if not swift_run.stdout.endswith(b"\n") or not rust_run.stdout.endswith(b"\n"):
        raise SystemExit("Expected a complete final result from both Swift and Rust")
    swift_lines = swift_run.stdout.decode("utf-8").replace("\r\n", "\n").split("\n")[:-1]
    rust_lines = rust_run.stdout.decode("utf-8").replace("\r\n", "\n").split("\n")[:-1]
    if len(swift_lines) != len(lines) or len(rust_lines) != len(lines):
        raise SystemExit(
            f"Expected {len(lines)} results, got {len(swift_lines)} from Swift and {len(rust_lines)} from Rust"
        )

    moving = settled = cut = 0
    for line, swift, rust in zip(lines, swift_lines, rust_lines, strict=True):
        if swift != rust:
            a, b = canonical(swift), canonical(rust)
            if a != b:
                differences += 1
                if differences <= 8:
                    a, b = a.split(" "), b.split(" ")
                    at = next(
                        (i for i, (x, y) in enumerate(zip(a, b, strict=False)) if x != y),
                        min(len(a), len(b)),
                    )
                    print(
                        "DIFFERENT",
                        line[:200],
                        "\n  at token",
                        at,
                        "\n  swift",
                        " ".join(a[max(0, at - 6) : at + 4]),
                        "\n  rust ",
                        " ".join(b[max(0, at - 6) : at + 4]),
                    )
        if line.startswith("timeline"):
            moving += bool(re.search(r" u [1-9]", swift))
            settled += bool(re.search(r" k [1-9][0-9]* [0-9]+ 1", swift))
            cut += bool(re.search(r" k [1-9][0-9]* [0-9]+ 0", swift))
    return differences, moving, settled, cut


differences = moving = settled = cut = 0
with TemporaryFile(dir=out) as inputs:
    case_offsets = array("Q")
    cases = chain(
        (make() for make in CASES for _ in range(args.random)),
        (case_groups() for _ in range(args.grouped)),
    )
    for line in cases:
        case_offsets.append(inputs.tell())
        inputs.write((line + "\n").encode("ascii"))
    rng.shuffle(case_offsets)
    for start in range(0, len(case_offsets), BATCH_SIZE):
        lines = []
        for offset in case_offsets[start : start + BATCH_SIZE]:
            inputs.seek(offset)
            lines.append(inputs.readline().decode("ascii").removesuffix("\n"))
        differences, batch_moving, batch_settled, batch_cut = compare_batch(lines, differences)
        moving += batch_moving
        settled += batch_settled
        cut += batch_cut
print(
    f"timeline runs that moved a value: {moving}, finished a change: {settled}, cancelled or replaced one: {cut}"
)
print(f"{len(case_offsets)} inputs, {len(case_offsets)} comparisons, {differences} differences")
if differences:
    raise SystemExit("ERROR: Rust and Swift differ")
