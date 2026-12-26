from fixtures import rig_cases
import argparse
import gzip
import base64
import os
from pathlib import Path
import struct
import subprocess
import time

parser = argparse.ArgumentParser(description="Compare model wire bytes and refusals under all three policies.")
parser.add_argument("out", type=Path, help="output directory from reference.py")
parser.add_argument("--seed", type=int, default=386)
parser.add_argument("--iterations", type=int, default=1024)
parser.add_argument("--seconds", type=int, help="run the original model fuzzer for this many seconds")
parser.add_argument("--first", type=int, default=0)
parser.add_argument("--save-inputs", type=Path, help="archive inputs for another architecture")
args = parser.parse_args()
archive = gzip.open(args.save_inputs, "wb") if args.save_inputs else None
if args.first < 0 or args.iterations < 0 or args.seconds is not None and args.seconds < 1:
    parser.error("iteration indices must be nonnegative and the duration positive")
out = args.out.resolve()
reference = out / ("swift-reference.exe" if os.name == "nt" else "swift-reference")
package = Path(__file__).resolve().parent
subprocess.run(["cargo", "build", "-j", "6", "--offline", "--release", "--example", "model_compare",
                "--target-dir", out / "target", "--manifest-path", package / "Cargo.toml"], check=True)
candidate = out / "target/release/examples" / ("model_compare.exe" if os.name == "nt" else "model_compare")
accepted = refused = 0

def compare(inputs):
    global accepted, refused
    if not inputs:
        return
    if archive:
        for data in inputs:
            archive.write(base64.b64encode(data) + b"\n")
    replies = []
    for program, rows in [(reference, [base64.b64encode(data) for data in inputs]),
                          (candidate, [data.hex().encode() for data in inputs])]:
        output = subprocess.check_output([program], input=b"\n".join(rows) + b"\n").splitlines()
        if len(output) != 3 * len(inputs):
            raise RuntimeError(f"{program.name} returned {len(output)} replies for {len(inputs)} inputs")
        replies.append(output)
    for i, (swift, rust) in enumerate(zip(*replies)):
        expected = swift if swift.startswith(b"!") else base64.b64decode(swift, validate=True).hex().encode()
        if rust != expected:
            (out / "difference.tgm").write_bytes(inputs[i // 3])
            raise SystemExit(f"difference in policy {i % 3}, input in {out / 'difference.tgm'}")
        if swift.startswith(b"!"):
            refused += 1
        else:
            accepted += 1

def generate(*arguments):
    return [base64.b64decode(s, validate=True) for s in subprocess.check_output([reference, *arguments]).splitlines()]

seeds = generate("seeds")
v1, = [data for data in seeds if data[4:8] == struct.pack("<I", 1)]
cases = [v1[:i] for i in range(len(v1) + 1)] + [v1 + b"\x00", b"TGM3" + struct.pack("<4I", 1, 0, 0, 0)]
for offset in range(0, len(v1) - 3, 4):
    for value in (0, 1, 2, 3, 4, 64, 257, 65536, 0x3f800000, 0x7f800000, 0xffffffff):
        cases.append(v1[:offset] + struct.pack("<I", value) + v1[offset + 4:])
cases.extend(seeds)
cases.extend(rig_cases())
for data in seeds:
    for word_offset in range(0, min(64, len(data)), 4):
        for value in (0, 2, 16, 257, 0xffffffff):
            cases.append(data[:word_offset] + struct.pack("<I", value) + data[word_offset + 4:])
    for cut in (0, 1, 3, 16, len(data) // 2, len(data) - 1):
        cases.append(data[:cut])
for first in range(0, len(cases), 32):
    compare(cases[first:first+32])
start = time.monotonic()
progress = start
index = args.first
while True:
    if args.seconds is None:
        size = min(32, args.first + args.iterations - index)
        if size == 0:
            break
    else:
        if time.monotonic() - start >= args.seconds:
            break
        size = 32
    batch = generate(str(args.seed), str(index), str(size))
    if len(batch) != size:
        raise RuntimeError(f"generator returned {len(batch)} cases at iteration {index}, expected {size}")
    compare(batch)
    index += size
    now = time.monotonic()
    if now - progress >= 60:
        print(f"{now-start:.1f}s, seed {args.seed}, next {index}, {accepted} accepted, {refused} refused", flush=True)
        progress = now
print(f"{time.monotonic()-start:.1f}s, seed {args.seed}, iterations [{args.first}, {index}), {accepted} accepted, {refused} refused, zero differences", flush=True)

if archive:
    archive.close()
