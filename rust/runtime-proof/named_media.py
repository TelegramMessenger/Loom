"""Prepare a page-local LPIB catalog from authored media and exported application images."""

import argparse
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


def discover(page):
    for folder in page.resolve().parents[:4]:
        for relative in ("media/media.json", "assets/media/media.json"):
            candidate = folder / relative
            if candidate.is_file():
                return candidate
    return None


def media_files(manifest):
    if manifest is None:
        return {}
    if manifest.stat().st_size > 4 << 20:
        raise ValueError("media manifest exceeds 4 MiB")
    root = manifest.resolve(strict=True).parent
    entries = json.loads(manifest.read_bytes())
    if not isinstance(entries, dict) or len(entries) > 65536:
        raise ValueError("invalid media manifest")
    result = {}
    for name, file in entries.items():
        if not isinstance(file, str) or not file or Path(file).is_absolute():
            raise ValueError(f"invalid media path for {name!r}")
        path = (root / file).resolve()
        if not path.is_relative_to(root):
            raise ValueError(f"media path leaves its manifest directory for {name!r}")
        result[name] = path
    return result


def lookup(name, files):
    if name in files:
        return files[name]
    matches = (k for k in files if k.endswith("*") and name.startswith(k[:-1]))
    return files.get(max(matches, key=len, default=None))


def prepare(args):
    files = media_files(args.media or discover(args.page))
    names = sorted(set(args.names))
    output = args.output.resolve()
    if output.exists():
        raise ValueError("catalog output already exists")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        catalog = Path(temp) / "pictures"
        catalog.mkdir()
        if args.base:
            shutil.copytree(args.base, catalog, dirs_exist_ok=True)
        for mode in ("day", "night"):
            (catalog / mode).mkdir(exist_ok=True)
        packets = {}
        for name in names:
            if not 0 < len(name.encode()) <= 120 or '\x00' in name:
                raise ValueError("invalid picture name")
            source = lookup(name, files)
            is_media = source is not None
            scale = 1.0
            if source is None and args.theme_export and "/" not in name and "\\" not in name:
                source = args.theme_export / "images" / (name + ".png")
                scale = args.export_scale
            if source is None or not source.is_file():
                continue
            key = source, scale
            if key not in packets:
                packet = Path(temp) / str(len(packets))
                with packet.open("wb") as out:
                    subprocess.run([args.encoder, source, str(scale)], stdout=out, check=True)
                packets[key] = packet
            for mode in ("day", "night"):
                target = catalog / mode / name.encode().hex()
                if not is_media and target.exists():
                    continue
                target.unlink(missing_ok=True)
                os.link(packets[key], target)
        catalog.rename(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("page", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("names", nargs="+")
    parser.add_argument("--encoder", required=True, type=Path)
    parser.add_argument("--base", type=Path, help="shared application catalog to extend")
    parser.add_argument("--media", type=Path, help="page host's media manifest")
    parser.add_argument("--theme-export", type=Path, help="LoomPreviewCanvas exported theme directory")
    parser.add_argument("--export-scale", type=float, default=2.0)
    args = parser.parse_args()
    if not math.isfinite(args.export_scale) or not 0.125 <= args.export_scale <= 16:
        parser.error("invalid exported image scale")
    prepare(args)


if __name__ == "__main__":
    main()
