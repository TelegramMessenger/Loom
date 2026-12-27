import argparse
import base64
import json
import math
import os
import random
import re
import shutil
import statistics
import struct
import subprocess
import sys
from array import array
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "bridge"))
import swift_bridge

parser = argparse.ArgumentParser(description="Make heavy glTF models with a program, read them with Swift and Rust in turns on one core, print the medians.")
parser.add_argument("out", type=Path, help="directory for build products and the models")
parser.add_argument("--runs", type=int, default=3, help="rounds of Swift and Rust in turns")
parser.add_argument("--repeats", type=int, default=5, help="readings of one file in one program run")
parser.add_argument("--core", default="2", help="core for taskset (used only where taskset exists)")
parser.add_argument("--only", help="regular expression for the names of the models")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
sources = crate.parents[1] / "Sources"
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"))
swiftc = os.environ.get("SWIFTC", "swiftc")
swift_program = out / "swift-bench"
rust_program = out / "target" / "release" / "examples" / "gltf_bench"
flags = ["-O", "-wmo", "-package-name", "Loom", "-I", out, *swift_bridge.include(out / "target"), "-module-cache-path", str(out / "modules")]
bridge = swift_bridge.build(out / "target", [swiftc, *flags])
objects = []
modules = ["LoomSIMD", "LoomWireBytes", "LoomModelPayload"]
if sys.platform != "darwin":
    modules.insert(0, "LoomPortableSIMD")
for module in modules:
    obj = out / f"{module}.o"
    subprocess.run([swiftc, *flags, "-parse-as-library", "-emit-object", "-emit-module", "-module-name", module,
                    "-emit-module-path", out / f"{module}.swiftmodule", *sorted((sources / module).glob("*.swift")), "-o", obj], check=True, cwd=out)
    objects.append(obj)
(out / "main.swift").write_text((crate / "bench.swift").read_text())
subprocess.run([swiftc, *flags, *sorted((sources / "LoomGLTF").glob("*.swift")), out / "main.swift", sources / "LoomUI" / "Portable" / "PortablePNG.swift",
                *objects, *bridge, "-o", swift_program], check=True, cwd=out)
subprocess.run(["cargo", "build", "--release", "--offline", "-j", "6", "--manifest-path", crate / "Cargo.toml", "--example", "gltf_bench"], env=env, check=True)
models_swift = out / "swift-models-bench"
models_rust = out / "target" / "release" / "examples" / "models_bench"
(out / "models").mkdir(exist_ok=True)
(out / "models" / "main.swift").write_text((crate.parent / "model-payload" / "bench.swift").read_text())
subprocess.run([swiftc, *flags, *sorted((sources / "LoomModelPayload").glob("*.swift")), out / "models" / "main.swift", *[obj for obj in objects if obj.name != "LoomModelPayload.o"], *bridge, "-o", models_swift], check=True, cwd=out)
subprocess.run(["cargo", "build", "--release", "--offline", "-j", "6", "--manifest-path", crate.parent / "model-payload" / "Cargo.toml", "--example", "models_bench"], env=env, check=True)


def pad(data, fill):
    return data + fill * (-len(data) % 4)


def glb(document, binary):
    text = pad(json.dumps(document, separators=(",", ":")).encode(), b" ")
    binary = pad(binary, b"\0")
    body = struct.pack("<II", len(text), 0x4E4F534A) + text + struct.pack("<II", len(binary), 0x004E4942) + binary
    return struct.pack("<III", 0x46546C67, 2, 12 + len(body)) + body


class Model:
    def __init__(self):
        self.binary = bytearray()
        self.views, self.accessors = [], []

    def add(self, data, component, kind, count, normalized=False, target=None, bounds=None, stride=None):
        while len(self.binary) % 4:
            self.binary.append(0)
        view = {"buffer": 0, "byteOffset": len(self.binary), "byteLength": len(data)}
        if target:
            view["target"] = target
        if stride:
            view["byteStride"] = stride
        self.views.append(view)
        self.binary += data
        accessor = {"bufferView": len(self.views) - 1, "componentType": component, "count": count, "type": kind}
        if normalized:
            accessor["normalized"] = True
        if bounds:
            accessor["min"], accessor["max"] = bounds
        self.accessors.append(accessor)
        return len(self.accessors) - 1

    def view(self, data, target=None):
        while len(self.binary) % 4:
            self.binary.append(0)
        self.views.append({"buffer": 0, "byteOffset": len(self.binary), "byteLength": len(data)})
        self.binary += data
        return len(self.views) - 1

    def document(self, **parts):
        document = {"asset": {"version": "2.0"}, "buffers": [{"byteLength": len(self.binary)}], "bufferViews": self.views, "accessors": self.accessors}
        document.update(parts)
        return document


def grid(side, scale=1.0):
    positions, normals, coordinates = array("f"), array("f"), array("f")
    for y in range(side):
        for x in range(side):
            u, v = x / (side - 1), y / (side - 1)
            height = 0.1 * math.sin(7 * u) * math.cos(5 * v)
            positions.extend((u * scale, v * scale, height * scale))
            normals.extend((-0.7 * math.cos(7 * u) * math.cos(5 * v) * 0.1, 0.5 * math.sin(7 * u) * math.sin(5 * v) * 0.1, 1.0))
            coordinates.extend((u, v))
    indices = array("I")
    for y in range(side - 1):
        for x in range(side - 1):
            a = y * side + x
            indices.extend((a, a + 1, a + side, a + 1, a + side + 1, a + side))
    return positions, normals, coordinates, indices


def colours(count, rng):
    return array("f", (rng.random() for _ in range(count * 4)))


def static_model(side, wide=True, normals=True, uv=False, colour=False, copies=1, scale=1.0, colour16=False):
    rng = random.Random(7)
    model = Model()
    meshes, nodes = [], []
    for copy in range(copies):
        positions, normal, coordinate, indices = grid(side, scale)
        count = side * side
        attributes = {"POSITION": model.add(positions.tobytes(), 5126, "VEC3", count, target=34962,
                                            bounds=([0.0, 0.0, -0.1 * scale], [scale, scale, 0.1 * scale]))}
        if normals:
            attributes["NORMAL"] = model.add(normal.tobytes(), 5126, "VEC3", count, target=34962)
        if uv:
            attributes["TEXCOORD_0"] = model.add(coordinate.tobytes(), 5126, "VEC2", count, target=34962)
        if colour:
            attributes["COLOR_0"] = model.add(colours(count, rng).tobytes(), 5126, "VEC4", count, target=34962)
        if colour16:
            attributes["COLOR_0"] = model.add(array("H", (rng.randrange(65536) for _ in range(count * 4))).tobytes(), 5123, "VEC4", count, normalized=True, target=34962)
        data = indices if wide else array("H", indices)
        index = model.add(data.tobytes(), 5125 if wide else 5123, "SCALAR", len(indices), target=34963)
        meshes.append({"primitives": [{"attributes": attributes, "indices": index}]})
        nodes.append({"mesh": copy, "translation": [copy * 1.5, 0, 0]})
    return glb(model.document(meshes=meshes, nodes=nodes, scenes=[{"nodes": list(range(copies))}], scene=0), bytes(model.binary))


def quantised_model(side):
    model = Model()
    positions, normals, coordinates, indices = grid(side)
    count = side * side
    pos = array("h")
    for i in range(count):
        pos.extend([round(v * 32767) for v in positions[i * 3:i * 3 + 3]] + [0])
    nor = array("b")
    for i in range(count):
        nor.extend([max(-127, min(127, round(v / max(1.0, abs(v)) * 127))) for v in normals[i * 3:i * 3 + 3]] + [0])
    uv = array("H", (round(v * 65535) for v in coordinates))
    colour = bytes((i * 37) & 255 for i in range(count * 4))
    attributes = {
        "POSITION": model.add(pos.tobytes(), 5122, "VEC3", count, normalized=True, target=34962, bounds=([-32767, -32767, -32767], [32767, 32767, 32767]), stride=8),
        "NORMAL": model.add(nor.tobytes(), 5120, "VEC3", count, normalized=True, target=34962, stride=4),
        "TEXCOORD_0": model.add(uv.tobytes(), 5123, "VEC2", count, normalized=True, target=34962),
        "COLOR_0": model.add(colour, 5121, "VEC4", count, normalized=True, target=34962),
    }
    index = model.add(indices.tobytes(), 5125, "SCALAR", len(indices), target=34963)
    document = model.document(meshes=[{"primitives": [{"attributes": attributes, "indices": index}]}], nodes=[{"mesh": 0, "scale": [1 / 32767] * 3}],
                              scenes=[{"nodes": [0]}], scene=0, extensionsUsed=["KHR_mesh_quantization"], extensionsRequired=["KHR_mesh_quantization"])
    return glb(document, bytes(model.binary))


def many_meshes(meshes=4000, nodes=10000, side=7):
    model = Model()
    positions, normals, _, indices = grid(side)
    count = side * side
    position = model.add(positions.tobytes(), 5126, "VEC3", count, target=34962, bounds=([0, 0, -0.1], [1, 1, 0.1]))
    normal = model.add(normals.tobytes(), 5126, "VEC3", count, target=34962)
    index = model.add(array("H", indices).tobytes(), 5123, "SCALAR", len(indices), target=34963)
    primitive = {"attributes": {"POSITION": position, "NORMAL": normal}, "indices": index}
    document = model.document(meshes=[{"primitives": [primitive]} for _ in range(meshes)],
                              nodes=[{"mesh": i, "translation": [i % 100, i // 100, 0], "name": f"part {i}"} for i in range(meshes)]
                              + [{"translation": [i % 10, i // 10, 0], "name": f"group {i}", "rotation": [0, 0, 0.3827, 0.9239]} for i in range(nodes - meshes)],
                              scenes=[{"nodes": list(range(nodes))}], scene=0)
    return glb(document, bytes(model.binary))


def skinned(joints=256, keys=600, side=100):
    rng = random.Random(11)
    model = Model()
    positions, normals, _, indices = grid(side)
    count = side * side
    attributes = {"POSITION": model.add(positions.tobytes(), 5126, "VEC3", count, target=34962, bounds=([0, 0, -0.1], [1, 1, 0.1])),
                  "NORMAL": model.add(normals.tobytes(), 5126, "VEC3", count, target=34962)}
    ids = bytearray()
    weights = array("f")
    for i in range(count):
        first = (i * 7) % (joints - 1)
        ids += bytes((first, first + 1, 0, 0))
        weights.extend((0.6, 0.4, 0.0, 0.0))
    attributes["JOINTS_0"] = model.add(bytes(ids), 5121, "VEC4", count, target=34962)
    attributes["WEIGHTS_0"] = model.add(weights.tobytes(), 5126, "VEC4", count, target=34962)
    index = model.add(indices.tobytes(), 5125, "SCALAR", len(indices), target=34963)
    inverse = array("f")
    for j in range(joints):
        inverse.extend((1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -j * 0.01, 0, 0, 1))
    bind = model.add(inverse.tobytes(), 5126, "MAT4", joints)
    nodes = [{"mesh": 0, "skin": 0}]
    for j in range(joints):
        nodes.append({"name": f"joint {j}", "translation": [0.01, 0, 0], "children": [j + 2]} if j < joints - 1 else {"name": f"joint {j}", "translation": [0.01, 0, 0]})
    times = model.add(array("f", (k / 30 for k in range(keys))).tobytes(), 5126, "SCALAR", keys, bounds=([0], [(keys - 1) / 30]))
    samplers, channels = [], []
    for j in range(joints):
        target = j + 1
        rotation = array("f")
        for _ in range(keys):
            q = [rng.gauss(0, 1) for _ in range(4)]
            n = math.sqrt(sum(v * v for v in q))
            rotation.extend(v / n for v in q)
        translation = array("f", (rng.uniform(-1, 1) for _ in range(keys * 3)))
        scale = array("f", (1 + rng.uniform(-0.1, 0.1) for _ in range(keys * 3)))
        for path, data, kind in (("rotation", rotation, "VEC4"), ("translation", translation, "VEC3"), ("scale", scale, "VEC3")):
            output = model.add(data.tobytes(), 5126, kind, keys)
            samplers.append({"input": times, "output": output, "interpolation": "LINEAR"})
            channels.append({"sampler": len(samplers) - 1, "target": {"node": target, "path": path}})
    document = model.document(meshes=[{"primitives": [{"attributes": attributes, "indices": index}]}], nodes=nodes,
                              skins=[{"joints": list(range(1, joints + 1)), "inverseBindMatrices": bind, "skeleton": 1}],
                              animations=[{"name": "long", "samplers": samplers, "channels": channels}], scenes=[{"nodes": [0, 1]}], scene=0)
    return glb(document, bytes(model.binary))


def morphing(targets=16, side=316, keys=2000, sparse=False):
    rng = random.Random(5)
    model = Model()
    positions, normals, _, indices = grid(side)
    count = side * side
    position = model.add(positions.tobytes(), 5126, "VEC3", count, target=34962, bounds=([0, 0, -0.1], [1, 1, 0.1]))
    normal = model.add(normals.tobytes(), 5126, "VEC3", count, target=34962)
    index = model.add(indices.tobytes(), 5125, "SCALAR", len(indices), target=34963)
    morphs = []
    for _ in range(targets):
        if sparse:
            chosen = sorted(rng.sample(range(count), count // 50))
            ids = model.view(array("I", chosen).tobytes())
            values = model.view(array("f", (rng.uniform(-0.05, 0.05) for _ in range(len(chosen) * 3))).tobytes())
            model.accessors.append({"componentType": 5126, "count": count, "type": "VEC3",
                                    "sparse": {"count": len(chosen), "indices": {"bufferView": ids, "componentType": 5125}, "values": {"bufferView": values}}})
            morphs.append({"POSITION": len(model.accessors) - 1})
        else:
            delta = array("f", (rng.uniform(-0.05, 0.05) for _ in range(count * 3)))
            morphs.append({"POSITION": model.add(delta.tobytes(), 5126, "VEC3", count, target=34962)})
    times = model.add(array("f", (k / 30 for k in range(keys))).tobytes(), 5126, "SCALAR", keys, bounds=([0], [(keys - 1) / 30]))
    weights = model.add(array("f", (rng.random() for _ in range(keys * targets))).tobytes(), 5126, "SCALAR", keys * targets)
    document = model.document(meshes=[{"primitives": [{"attributes": {"POSITION": position, "NORMAL": normal}, "indices": index, "targets": morphs}], "weights": [0.0] * targets}],
                              nodes=[{"mesh": 0}], scenes=[{"nodes": [0]}], scene=0,
                              animations=[{"samplers": [{"input": times, "output": weights, "interpolation": "LINEAR"}], "channels": [{"sampler": 0, "target": {"node": 0, "path": "weights"}}]}])
    return glb(document, bytes(model.binary))


def as_text(data):
    json_length = struct.unpack_from("<I", data, 12)[0]
    document = json.loads(data[20:20 + json_length])
    binary = data[28 + json_length:]
    document["buffers"][0]["uri"] = "data:application/octet-stream;base64," + base64.b64encode(binary).decode()
    return json.dumps(document, separators=(",", ":")).encode()


makers = {
    "1M triangles, 32 bit indices, positions only": lambda: static_model(708, normals=False),
    "1M triangles, 32 bit indices, normals, uv, colour": lambda: static_model(708, uv=True, colour=True),
    "1M triangles, 16 bit indices, 8 meshes with normals": lambda: static_model(256, wide=False, copies=8),
    "1M triangles, quantised attributes": lambda: quantised_model(708),
    "1M triangles, 16 bit colours": lambda: static_model(708, colour16=True),
    "10,000 nodes, 4,000 small meshes": many_meshes,
    "skin with 256 joints, 600 keys per channel": skinned,
    "16 morph targets of 100k vertices, 2000 keys": morphing,
    "16 sparse morph targets of 100k vertices, 2000 keys": lambda: morphing(sparse=True),
    "base64 buffer in .gltf text, 300k triangles": lambda: as_text(static_model(388, uv=True)),
    "short: 1,000 triangles with normals": lambda: static_model(24, uv=True),
    "short: skin with 16 joints, 30 keys": lambda: skinned(16, 30, 12),
    "short: 8 morph targets of 400 vertices, 30 keys": lambda: morphing(8, 20, 30),
}
files = {}
for name, make in makers.items():
    if args.only and not re.search(args.only, name):
        continue
    target = out / (re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-") + (".gltf" if ".gltf" in name else ".glb"))
    if not target.exists() or target.stat().st_mtime < Path(__file__).stat().st_mtime:
        target.write_bytes(make())
    files[name] = target


def repeats_for(path):
    return max(args.repeats, min(400, int(4e7 / path.stat().st_size)))


def run(program, path):
    command = [program, path, str(repeats_for(path))]
    timer = shutil.which("time")
    if timer:
        command = [timer, *(["-l"] if sys.platform == "darwin" else ["-f", "PEAK_KB %M FAULTS %R"]), *command]
    if shutil.which("taskset"):
        command = ["taskset", "-c", args.core, *command]
    done = subprocess.run(command, capture_output=True, text=True)
    if done.returncode:
        raise SystemExit(f"{program.name} stopped with {done.returncode} on {path.name}: {done.stderr[:300]}")
    output = done.stdout
    if sys.platform == "darwin":
        peak = re.search(r"(\d+)\s+maximum resident set size", done.stderr)
        faults = re.search(r"(\d+)\s+page reclaims", done.stderr)
        megabytes, count = (int(peak.group(1)) / 1048576 if peak else 0), (int(faults.group(1)) if faults else 0)
    else:
        found_peak = re.search(r"PEAK_KB (\d+) FAULTS (\d+)", done.stderr)
        megabytes, count = (int(found_peak.group(1)) / 1024, int(found_peak.group(2))) if found_peak else (0, 0)
    found = {key: float(value) for key, value in re.findall(r"(median|best|worst) ([\d.]+)", output)}
    found["peak"], found["faults"] = megabytes, count
    found["payload"], found["check"], found["note"] = re.search(r"payload (-?\d+) \| check (\w+) \| note (.*)", output).groups()
    return found


results = {name: {"swift": [], "rust": []} for name in files}
for _ in range(args.runs):
    print("load", *(f"{value:.2f}" for value in os.getloadavg()), flush=True)
    for name, path in files.items():
        results[name]["swift"].append(run(swift_program, path))
        results[name]["rust"].append(run(rust_program, path))


def middle(name, system, field):
    return statistics.median(run[field] for run in results[name][system])


print("| model | size MB | payload MB | Swift median ms | Swift worst ms | Swift peak MB | Rust median ms | Rust worst ms | Rust peak MB | times faster (median) | page faults per reading, Swift / Rust | same payload |")
print("|---|---|---|---|---|---|---|---|---|---|---|---|")
for name, path in files.items():
    swift, rust = middle(name, "swift", "median"), middle(name, "rust", "median")
    first = results[name]["swift"][0], results[name]["rust"][0]
    if first[0]["payload"] == "-1":
        print(f"REFUSED {name}: Swift {first[0]['note']} | Rust {first[1]['note']}", file=sys.stderr)
    same = first[0]["payload"] == first[1]["payload"] and first[0]["check"] == first[1]["check"]
    print(f"| {name} | {path.stat().st_size / 1048576:.1f} | {max(0, int(first[0]['payload'])) / 1048576:.1f} | {swift:.3g} | {middle(name, 'swift', 'worst'):.3g} | {middle(name, 'swift', 'peak'):.0f} | "
          f"{rust:.3g} | {middle(name, 'rust', 'worst'):.3g} | {middle(name, 'rust', 'peak'):.0f} | {swift / rust:.2f} | {middle(name, 'swift', 'faults') / repeats_for(path):.0f} / {middle(name, 'rust', 'faults') / repeats_for(path):.0f} | {'yes' if same else 'NO'} |")

payloads = {}
for name, path in files.items():
    target = path.with_suffix(".payload")
    if not target.exists() or target.stat().st_mtime < path.stat().st_mtime:
        subprocess.run([swift_program, path, "1", target], check=True, capture_output=True)
    if target.exists() and target.stat().st_size:
        payloads[name] = target

models = {name: {"swift": [], "rust": []} for name in payloads}
for _ in range(args.runs):
    for name, path in payloads.items():
        models[name]["swift"].append(run(models_swift, path))
        models[name]["rust"].append(run(models_rust, path))

print()
print("| payload | size MB | Swift median ms | Swift worst ms | Swift peak MB | Rust median ms | Rust worst ms | Rust peak MB | times faster (median) | page faults per reading, Swift / Rust | same payload |")
print("|---|---|---|---|---|---|---|---|---|---|---|")
for name, path in payloads.items():
    def middle_of(system, field):
        return statistics.median(run[field] for run in models[name][system])
    swift, rust = middle_of("swift", "median"), middle_of("rust", "median")
    first = models[name]["swift"][0], models[name]["rust"][0]
    same = first[0]["payload"] == first[1]["payload"] and first[0]["check"] == first[1]["check"]
    repeats = repeats_for(path)
    print(f"| {name} | {path.stat().st_size / 1048576:.1f} | {swift:.3g} | {middle_of('swift', 'worst'):.3g} | {middle_of('swift', 'peak'):.0f} | "
          f"{rust:.3g} | {middle_of('rust', 'worst'):.3g} | {middle_of('rust', 'peak'):.0f} | {swift / rust:.2f} | "
          f"{middle_of('swift', 'faults') / repeats:.0f} / {middle_of('rust', 'faults') / repeats:.0f} | {'yes' if same else 'NO'} |")
