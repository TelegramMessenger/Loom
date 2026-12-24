#!/usr/bin/env python3
import json, pathlib, struct, sys

def main():
    if len(sys.argv) < 3:
        sys.exit("usage: bundle.py out.bin prefix=folder [prefix=folder ...]")
    files = {}
    for spec in sys.argv[2:]:
        prefix, folder = spec.split("=", 1)
        root = pathlib.Path(folder)
        for path in sorted(root.rglob("*")):
            if path.is_file() and not path.name.startswith("."):
                files[(prefix + "/" + path.relative_to(root).as_posix()).strip("/")] = path.read_bytes()
    index, blobs, offset = [], [], 0
    for name, data in files.items():
        index.append([name, offset, len(data)])
        blobs.append(data)
        offset += len(data)
    head = json.dumps(index, separators=(",", ":")).encode()
    out = pathlib.Path(sys.argv[1])
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(b"LOOMFS1\n" + struct.pack("<I", len(head)) + head + b"".join(blobs))
    print(f"{out}: {len(files)} files, {offset + len(head) + 12} bytes")

main()
