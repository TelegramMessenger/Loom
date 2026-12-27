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


def projection_directory(row, corpus=None):
    bundle = Path(row["bundle"])
    root = Path(row.get("corpus", corpus if corpus is not None else bundle.parent.parent))
    return Path(row.get("projection", root / "projection" / bundle.name))


def projected_op(bundle, outcome, scale, projection=None):
    directory = Path(projection) if projection is not None else bundle.parent.parent / "projection" / bundle.name
    source = directory / "steps.gz"
    if not source.is_file():
        return None
    x = (outcome["x"] + 0.5) / scale
    y = (outcome["y"] + 0.5) / scale
    with gzip.open(source, "rb") as stream:
        for _ in range(outcome["step"] * 2 + 1):
            header = stream.read(4)
            if len(header) != 4:
                return None
            length, = struct.unpack("<I", header)
            stream.seek(length, 1)
        header = stream.read(4)
        if len(header) != 4:
            return None
        length, = struct.unpack("<I", header)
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


def picture_kind(name):
    prefix, separator, _ = name.partition(":")
    if name.startswith("placement:"):
        return "picture placement"
    if separator and prefix in ("theme", "peer", "photo", "emoji", "avatar", "sf", "lottie"):
        return f"named picture ({prefix}:)"
    if name.startswith("icon."):
        return "named picture (icon.)"
    return "named picture"


def cause(outcome, bundle, scale, projection=None):
    if outcome["status"] == "different":
        kind = "viewport dimensions" if "swiftSize" in outcome else "RGBA pixel difference"
        if "x" in outcome:
            op = projected_op(bundle, outcome, scale, projection)
            if op:
                kind += f" within Swift projected {op} bounds"
        return outcome["step"], kind
    message = outcome.get("error", "unknown capture failure")
    slot = re.search(r"hosted slot .+ at step (\d+): Swift unbound \d+, Rust unbound \d+", message)
    if slot:
        return int(slot[1]), "hosted slot"
    match = re.search(r"frame (\d+): ([^\n]+)", message)
    if match:
        kind = match[2].rstrip('"')
        prop = re.fullmatch(r"missing display property (\d+) on element \d+", kind)
        if prop:
            key = int(prop[1])
            kind = f"missing display property {property_names().get(key, key)}"
        if kind.startswith("picture "):
            kind = picture_kind(kind.removeprefix("picture ").removesuffix(": Resource"))
        if kind.startswith("hosted slot "):
            kind = "hosted slot"
        return int(match[1]), kind
    diagnostic = message.split("Error: ")[-1].strip('"')
    if diagnostic.startswith("Rust emitted no frame") or diagnostic.startswith("incomplete Rust pixel stream"):
        picture = re.search(r'missing picture "([^"\n]+)"', message)
        diagnostic = picture_kind(picture[1]) if picture else "Rust capture without a complete frame"
    checkpoint = re.search(r"at (?:checkpoint|step) (\d+)", message)
    return int(checkpoint[1]) if checkpoint else 0, diagnostic


def visible(row):
    return all(row[s]["nonuniformFrames"] or row[s].get("whiteHost", {}).get("nonuniformFrames", 0)
               for s in ("1", "2"))


def first_cause(row, bundle, projection=None):
    if row["status"] == "equal":
        if "1" not in row or visible(row):
            return None
        return "uniform frames"
    if row.get("firstCause"):
        return row["firstCause"]
    if projection is None:
        projection = row.get("projection")
    issues = [cause(row[s], bundle, int(s), projection) for s in ("1", "2")
              if s in row and row[s]["status"] != "equal"]
    label = min(issues, key=lambda issue: issue[0])[1] if issues else row["error"]
    return " ".join(label.split())


def recording_path(path):
    return path if path.startswith("/") else path.replace("\\", "/")


def page_name(path):
    path = recording_path(path)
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
    with output.open("w", encoding="utf-8") as file:
        print("cause\tpages\texamples", file=file)
        for label, pages in sorted(groups.items(), key=lambda item: (-len(item[1]), item[0])):
            print(label, len(pages), " | ".join(sorted(pages)[:3]), sep="\t", file=file)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("results", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    with args.results.open(encoding="utf-8") as rows:
        write_causes(map(json.loads, rows), args.output)
