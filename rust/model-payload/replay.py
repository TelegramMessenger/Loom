import argparse
import base64
import gzip
from itertools import islice
from pathlib import Path
import subprocess

parser = argparse.ArgumentParser(description="Replay the archived model inputs using the two native readers.")
parser.add_argument("swift", type=Path)
parser.add_argument("rust", type=Path)
parser.add_argument("inputs", type=Path)
args = parser.parse_args()
counts = [0, 0]
with gzip.open(args.inputs, "rb") as stream:
    while rows := list(islice(stream, 64)):
        hex_rows = [base64.b64decode(row.strip(), validate=True).hex().encode() for row in rows]
        old = subprocess.check_output([args.swift.resolve()], input=b"".join(rows)).splitlines()
        new = subprocess.check_output([args.rust.resolve()], input=b"\n".join(hex_rows) + b"\n").splitlines()
        if len(old) != len(rows)*3 or len(new) != len(old):
            raise RuntimeError("incomplete comparison batch")
        for a, b in zip(old, new):
            refusal = a.startswith(b"!")
            expected = a if refusal else base64.b64decode(a, validate=True).hex().encode()
            if expected != b:
                raise SystemExit(f"difference at comparison {sum(counts)}")
            counts[int(refusal)] += 1
print(f"{sum(counts)} comparisons, {counts[0]} accepted, {counts[1]} refused, zero differences")
