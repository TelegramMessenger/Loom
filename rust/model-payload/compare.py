import argparse
import base64
import os
from pathlib import Path
import struct
import subprocess

parser = argparse.ArgumentParser(description="Compare model wire bytes and refusals under all three policies.")
parser.add_argument("out", type=Path, help="output directory from reference.py")
parser.add_argument("--seed", type=int, default=386)
parser.add_argument("--iterations", type=int, default=1024)
args = parser.parse_args()
out = args.out.resolve()
reference = out / ("swift-reference.exe" if os.name == "nt" else "swift-reference")
package = Path(__file__).resolve().parent
subprocess.run(["cargo", "build", "-j", "6", "--offline", "--release", "--example", "model_compare",
                "--target-dir", out / "target", "--manifest-path", package / "Cargo.toml"], check=True)
candidate = out / "target/release/examples" / ("model_compare.exe" if os.name == "nt" else "model_compare")
accepted = refused = skipped = 0

def compare(inputs):
    global accepted, refused
    if not inputs:
        return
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
for first in range(0, len(cases), 32):
    compare([data for data in cases[first:first+32] if data[4:8] not in (b"\x02\0\0\0", b"\x03\0\0\0")])
for first in range(0, args.iterations, 32):
    batch = generate(str(args.seed), str(first), str(min(32, args.iterations - first)))
    supported = [data for data in batch if data[:4] != b"TGM3" or data[4:8] not in (b"\x02\0\0\0", b"\x03\0\0\0")]
    skipped += len(batch) - len(supported)
    compare(supported)
print(f"{accepted} accepted, {refused} refused, zero differences. {skipped} v2/v3 generator inputs outside v1 coverage.")
