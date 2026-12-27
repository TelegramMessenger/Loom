import argparse
import gzip
import json
import os
from pathlib import Path
import shutil
import struct
import tempfile

import pixels
from picture_catalog import catalog_for, picture_key


def picture(swift, rust, scale):
    with tempfile.TemporaryFile() as copy:
        class Recording:
            def read(self, count):
                data = swift.read(count)
                copy.write(data)
                return data

        result = pixels.compare(Recording(), rust, 1, scale, [])
        if result.get("nonuniformFrames") != 1 or result.get("unboundMedia"):
            raise ValueError(f"child at {scale}x: {result}")
        copy.seek(0)
        _, (_, _, _, width, height) = pixels.frame_header(copy, "child", 0)
        if max(width, height) > 4096:
            raise ValueError("oversized child")
        data = bytearray(copy.read())
    alpha = data[3::4]
    red = data[0::4]
    for dst, source in ((0, data[2::4]), (1, data[1::4]), (2, red)):
        data[dst::4] = bytes((value * a + 127) // 255 for value, a in zip(source, alpha))
    return width, height, struct.pack("<4sIId", b"LPIB", width, height, scale) + data


def project(args, work, env):
    page = work / "child.loomb"
    shutil.copyfile(args.bundle / "page.loomb", page)
    shutil.copyfile(args.mock, work / "child.mock.json")
    libraries = args.bundle / "page.libraries.json"
    if libraries.is_file():
        shutil.copyfile(libraries, work / "child.libraries.json")
    bundle = work / "opening"
    with pixels.capture([args.swift, "prepare", page, bundle], 180, env) as stream:
        stream.read()
    descriptor = bundle / "script.json"
    model = json.loads(descriptor.read_text(encoding="utf-8"))
    model["scripts"] = [dict(name="default", scenario="default", steps=[])]
    descriptor.write_text(json.dumps(model), encoding="utf-8")
    (bundle / "steps").write_text("1")
    hosts = work / "hosts"
    hosts.touch()
    with pixels.capture([args.swift, "project", bundle, hosts], 180, env) as stream:
        with gzip.open(work / "steps.gz", "wb", compresslevel=1) as output:
            shutil.copyfileobj(stream, output)
    return bundle


def export(args):
    env = dict(os.environ, LC_ALL="C", TZ="UTC", SWIFT_DETERMINISTIC_HASHING="1",
               LOOM_PROOF_SLOT_AUDIT="1", LOOM_CAPTURE_RETAIN_RESOURCES="1")
    env.pop("LOOM_PROOF_WHITE_HOST", None)
    mode = "night" if json.loads(args.mock.read_text(encoding="utf-8")).get("theme") == "dark" else "day"
    catalog = env.get("LOOM_PROOF_PICTURE_CATALOG")
    if args.output.exists():
        raise ValueError("output already exists")
    with tempfile.TemporaryDirectory(dir=args.output.parent) as work:
        work = Path(work)
        opening = project(args, work, env)
        directory = work / "frames"
        directory.mkdir()
        entries = []
        for scale in (1, 2):
            if catalog:
                env["LOOM_PROOF_PICTURE_CATALOG"] = str(catalog_for(Path(catalog), args.bundle, scale))
            left = [args.swift, "pixels", opening, str(scale)]
            right = [args.rust, opening, work / "hosts", str(scale)]
            with pixels.capture(left, 180, env) as swift, pixels.capture(
                    right, 180, env, work / "steps.gz") as rust:
                width, height, packet = picture(swift, rust, scale)
            if scale == 1:
                size = width, height
            elif (width, height) != (size[0] * 2, size[1] * 2):
                raise ValueError("child sizes disagree")
            entry = dict(name=args.name, mode=mode, width=size[0], height=size[1],
                         scale=scale, file=f"{scale}.lpib")
            picture_key(entry)
            (directory / entry["file"]).write_bytes(packet)
            entries.append(entry)
        (directory / "images.json").write_text(json.dumps(entries) + "\n", encoding="utf-8")
        directory.rename(args.output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    for arg in ("bundle", "mock", "swift", "rust", "output"):
        parser.add_argument(arg, type=Path)
    parser.add_argument("--name", required=True)
    export(parser.parse_args())
