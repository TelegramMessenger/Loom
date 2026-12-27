import argparse
from collections import defaultdict
from functools import cache
import gzip
import json
from pathlib import Path
import re
import struct


@cache
def property_names():
    source = Path(__file__).resolve().parents[1] / "compiler/src/document.rs"
    table = source.read_text().split("prop_keys! {", 1)[1].split("}", 1)[0]
    return {int(key): name for name, key in re.findall(r'= "([^"]+)" => (\d+)', table)}


def projected_op(bundle, outcome, scale):
    source = bundle.parent.parent / "projection" / bundle.name / "steps.gz"
    if not source.is_file():
        return None
    x = (outcome["x"] + 0.5) / scale
    y = (outcome["y"] + 0.5) / scale
    with gzip.open(source, "rb") as stream:
        for _ in range(outcome["step"] * 2 + 1):
            length, = struct.unpack("<I", stream.read(4))
            stream.seek(length, 1)
        length, = struct.unpack("<I", stream.read(4))
        if length > 64 << 20:
            return None
        transcript = stream.read(length)
    top = None
    for row in transcript.splitlines():
        if b"\tdisplay." not in row:
            continue
        fields = row.split(b"\t", 3)[-1]
        match = re.match(rb"^\[(ellipse|fill|corners|stroke|text|vector|image|group),\[((?:d[0-9a-f]{16},){3}d[0-9a-f]{16})\]", fields)
        if match:
            left, top_edge, width, height = [struct.unpack(">d", bytes.fromhex(v[1:].decode()))[0] for v in match[2].split(b",")]
            if left <= x < left + width and top_edge <= y < top_edge + height:
                top = match[1].decode()
    return top


def cause(outcome, bundle, scale):
    if outcome["status"] == "different":
        kind = "viewport dimensions" if "swiftSize" in outcome else "RGBA pixel difference"
        if "x" in outcome:
            op = projected_op(bundle, outcome, scale)
            if op:
                kind += f" within Swift projected {op} bounds"
        return outcome["step"], kind
    message = outcome.get("error", "unknown capture failure")
    match = re.search(r"frame (\d+): ([^\n]+)", message)
    if match:
        kind = match[2].rstrip('"')
        prop = re.fullmatch(r"missing display property (\d+) on element \d+", kind)
        if prop:
            key = int(prop[1])
            kind = f"missing display property {property_names().get(key, key)}"
        if kind.startswith("picture "):
            name = kind.removeprefix("picture ").removesuffix(": Resource")
            prefix, separator, _ = name.partition(":")
            if name.startswith("placement:"):
                kind = "picture placement"
            elif separator and prefix in ("theme", "peer", "photo"):
                kind = f"named picture ({prefix}:)"
            elif name.startswith("icon."):
                kind = "named picture (icon.)"
            else:
                kind = "named picture"
        if kind.startswith("hosted slot "):
            kind = "hosted slot"
        return int(match[1]), kind
    diagnostic = message.split("Error: ")[-1].strip('"')
    if diagnostic.startswith("Rust emitted no frame") or diagnostic.startswith("incomplete Rust pixel stream"):
        diagnostic = "Rust capture without a complete frame"
    checkpoint = re.search(r"at checkpoint (\d+)", message)
    return int(checkpoint[1]) if checkpoint else 0, diagnostic


def first_cause(row, bundle):
    if row["status"] == "equal":
        if all(row.get(s, {}).get("nonuniformFrames", 1) > 0 for s in ("1", "2")):
            return None
        return "uniform frames"
    issues = [cause(row[s], bundle, int(s)) for s in ("1", "2")
              if s in row and row[s]["status"] != "equal"]
    label = min(issues, key=lambda issue: issue[0])[1] if issues else row["error"]
    return " ".join(label.split())


def page_name(path):
    for marker in ("/telegram/packages/", "/generated/", "/Devkit/", "/rust/compiler/", "/Sources/", "/Tests/", "/Benchmarks/", "/widget/", "/finder/"):
        if marker in path:
            return marker[1:] + path.split(marker, 1)[1]
    return path


def write_causes(rows, output):
    groups = defaultdict(list)
    for row in rows:
        if row.get("recorded") is False:
            continue
        label = first_cause(row, Path(row.get("bundle", ".")))
        if label:
            groups[label].append(page_name(row["page"]))
    with output.open("w") as file:
        print("cause\tpages\texamples", file=file)
        for label, pages in sorted(groups.items(), key=lambda item: (-len(item[1]), item[0])):
            print(label, len(pages), " | ".join(sorted(pages)[:3]), sep="\t", file=file)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("results", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    with args.results.open() as rows:
        write_causes(map(json.loads, rows), args.output)
