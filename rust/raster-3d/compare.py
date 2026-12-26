import argparse
import os
from pathlib import Path
from statistics import median
import subprocess
import sys
import tempfile
import zipfile

parser = argparse.ArgumentParser(description="Compare whole Loom3D frames and ASCII buffers with the Swift renderer.")
parser.add_argument("out", type=Path, help="scratch directory for the release builds")
parser.add_argument("--driver", action="store_true", help="also compare public Swift draws before and after the switch")
parser.add_argument("--cases", type=int, default=2048, help="number of seeded pictures in addition to fixed cases")
parser.add_argument("--save", type=Path, help="save the scene stream including Swift pixels")
parser.add_argument("--replay", type=Path, help="compare a saved stream without building Swift")
parser.add_argument("--bench", type=int, metavar="RUNS", help="also take medians of this many timed draws per case")
parser.add_argument("--rounds", type=int, default=1, help="interleave benchmark rounds and take the median of medians")
args = parser.parse_args()
if not 1 <= args.rounds <= 99 or args.cases < 0 or (args.bench is not None and not 1 <= args.bench <= 1000):
    parser.error("invalid case or benchmark count")
if args.replay and (args.bench or args.save or args.driver):
    parser.error("--replay is not compatible with --bench, --driver or --save")

crate = Path(__file__).resolve().parent
root = crate.parents[1]
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
exe = ".exe" if os.name == "nt" else ""
reference = out / ("reference" + exe)
probe = out / ("bench" + exe)
rust = out / "target" / "release" / "examples" / ("raster_compare" + exe)


def write_changed(path, content):
    if not path.exists() or path.read_text(encoding="utf-8") != content:
        path.write_text(content, encoding="utf-8")


def build_reference():
    base = "83b3c375109c64009e87b3e310ed47b1994a0a7c"
    source = out / base
    sources = source / "Sources"
    if not (source / "complete").exists():
        with tempfile.TemporaryFile(dir=out) as archive:
            subprocess.run(["git", "archive", "--format=zip", base, "Sources"],
                           cwd=root, stdout=archive, check=True)
            with zipfile.ZipFile(archive) as snapshot:
                snapshot.extractall(source)
        (source / "complete").touch()
    target = out / "target"
    subprocess.run(["cargo", "build", "--release", "--locked", "-p", "loom-bridge",
                    "--target-dir", target], cwd=crate, check=True)
    library = target / "release" / ("loom_bridge.lib" if os.name == "nt" else "libloom_bridge.a")
    link_flags = [library]
    if os.name == "nt":
        link_flags.extend(["-lntdll", "-luserenv", "-lws2_32", "-ldbghelp"])
    elif sys.platform.startswith("linux"):
        link_flags.extend(["-lpthread", "-ldl", "-lm"])
    modules = out / "modules"
    modules.mkdir(exist_ok=True)
    clang = modules / "module.modulemap"
    header = sources / "Loom2DAtomics" / "include" / "Loom2DAtomics.h"
    write_changed(clang, 'module Loom2DAtomics { header "' + header.as_posix() + '" export * }\n')
    bridge = root / "rust" / "bridge" / "include"
    swiftc = ["swiftc", "-O", "-wmo", "-j", "4", "-package-name", "loom", "-I", modules,
              "-I", bridge]
    objects = []

    def compile_module(name, files, destination=modules):
        module = destination / (name + ".swiftmodule")
        obj = destination / (name + ".o")
        dependencies = [*files, *objects, clang, header, Path(__file__)]
        if name in ("LoomDeformables", "Loom3DPhysics", "LoomBridge", "Loom3D"):
            dependencies.append(bridge / "module.modulemap")
            dependencies.extend(bridge.glob("*.h"))
        if not obj.exists() or not module.exists() or any(p.stat().st_mtime > obj.stat().st_mtime for p in dependencies):
            listing = destination / (name + ".rsp")
            write_changed(listing, "".join('"' + p.as_posix() + '"\n' for p in files))
            subprocess.run(swiftc + ["-module-name", name, "-enable-testing", "-parse-as-library",
                                     "-emit-module", "-emit-module-path", module, "-emit-object",
                                     "-o", obj, "@" + str(listing)], check=True)
        return obj

    for name in ("LoomPortableSIMD", "LoomSIMD", "LoomGeometry", "LoomCoreAnimation", "LoomGame", "LoomWireBytes",
                 "LoomCore", "LoomWorkers", "LoomDeformables", "LoomModelPayload", "Loom3DPhysics"):
        files = sorted((sources / name).rglob("*.swift"))
        if name == "LoomSIMD":
            exported = modules / "LoomSIMD.swift"
            write_changed(exported, "@_exported import LoomPortableSIMD\n")
            files = [exported if f.name == exported.name else f for f in files]
        objects.append(compile_module(name, files))
    ui = sources / "LoomUI" / "Portable"
    protocol = (ui / "ImageSource.swift").read_text(encoding="utf-8")
    start = protocol.index("public protocol LoomModelAssetSource:")
    declaration = protocol[start:protocol.index("\n}", start) + 2]
    interface = modules / "ModelAssetSource.swift"
    write_changed(interface, "import Foundation\n" + declaration + "\n")
    objects.append(compile_module("LoomUI", [ui / "AudioHooks.swift", ui / "PortablePNG.swift",
                                             ui / "ShaderTextureSpec.swift", interface]))

    def link(target, renderer, flags):
        driver = crate / "reference.swift"
        if not target.exists() or any(p.stat().st_mtime > target.stat().st_mtime for p in (driver, renderer, library, *objects, Path(__file__))):
            subprocess.run(["swiftc", *flags, *swiftc[1:], driver, renderer, *objects, *link_flags, "-o", target], check=True)

    inputs = sources / "Loom3D" / "Portable"
    files = sorted(inputs.glob("*.swift"))
    plain = compile_module("Loom3D", files)
    link(reference, plain, [])
    if not args.bench and not args.driver:
        return

    source = inputs / "SceneRaster3D.swift"
    original = source.read_text(encoding="utf-8")
    modified = original.replace("private var frame = RasterFrame3D()", "var forcedLanes: Int?\n    private var frame = RasterFrame3D()")
    modified = modified.replace("let count = max(1, min(bands, cores,", "let count = forcedLanes ?? max(1, min(bands, cores,")
    if modified.count("forcedLanes") != 2:
        raise RuntimeError("Swift lane selection changed")
    copy = out / source.name
    write_changed(copy, modified)
    files[files.index(source)] = copy
    obj = compile_module("Loom3D", files, out)
    if args.bench:
        link(probe, obj, ["-I", out, "-D", "FORCE_LANES"])
    if not args.driver:
        return

    main = out / "main.swift"
    write_changed(main, (crate / "reference.swift").read_text(encoding="utf-8"))

    def build_driver(name, renderer, path):
        target = out / (name + exe)
        subprocess.run(["swiftc", "-D", "DRIVER", "-I", path, *swiftc[1:], main, crate / "driver.swift",
                        renderer, *objects, *link_flags, "-o", target], check=True)
        return target

    before = build_driver("before", obj, out)
    changed = out / "switched"
    changed.mkdir(exist_ok=True)
    objects.append(compile_module("LoomBridge", sorted((root / "Sources/LoomBridge").glob("*.swift")), changed))
    swiftc[1:1] = ["-I", changed]
    inputs = root / "Sources/Loom3D/Portable"
    files = sorted(inputs.glob("*.swift"))
    for filename, old, new in [
        ("SceneRaster3D.swift", "private var packet = RasterPacket3D()",
         "var forcedLanes: Int? { didSet { packet.forcedLanes = forcedLanes ?? 0 } }\n    private var packet = RasterPacket3D()"),
        ("RasterPacket3D.swift", "count(width); count(height); count(0)", "count(width); count(height); count(forcedLanes)"),
    ]:
        text = (inputs / filename).read_text(encoding="utf-8")
        if text.count(old) != 1:
            raise RuntimeError(f"Swift lane selection changed in {filename}")
        if filename == "RasterPacket3D.swift":
            text = text.replace("var words: [UInt32]", "var forcedLanes = 0\n    var words: [UInt32]")
        copy = changed / filename
        write_changed(copy, text.replace(old, new))
        files[files.index(inputs / filename)] = copy
    after = build_driver("after", compile_module("Loom3D", files, changed), changed)
    for case in [[str(args.cases)]] + [
        [scene, str(width), str(height), str(lanes), "0"]
        for scene in ("boxes", "models") for width, height in ((320, 240), (800, 600), (1920, 1080)) for lanes in (1, 6)
    ]:
        with tempfile.TemporaryFile(dir=out) as a, tempfile.TemporaryFile(dir=out) as b:
            subprocess.run([before, *case], stdout=a, check=True)
            subprocess.run([after, *case], stdout=b, check=True)
            a.seek(0)
            b.seek(0)
            while True:
                chunk = a.read(1 << 20)
                if chunk != b.read(1 << 20):
                    raise RuntimeError(f"Driver pixels differ for {case}, near byte {a.tell() - len(chunk)}")
                if not chunk:
                    break
            print("Matched", *case, a.tell(), "bytes", flush=True)


def benchmark(runs):
    print("scene size lanes swift_ms scoped_ms pooled_ms pooled_speedup swift_bytes scoped_bytes pooled_bytes")
    for scene in ("simple", "heavy", "simple-turn", "heavy-turn"):
        mode = ["turn"] if scene.endswith("-turn") else []
        for width, height in ((320, 240), (800, 600), (1920, 1080)):
            case = [str(width), str(height), scene]
            data = subprocess.check_output([reference, "scene", *case])
            for lanes in ("1", "6"):
                if data != subprocess.check_output([probe, "scene", *case, lanes]):
                    raise RuntimeError(f"Swift pixels changed with {lanes} lanes in {case}")
                commands = [
                    ([probe, "bench", *case, lanes, str(runs)], None),
                    ([rust, "bench", lanes, str(runs), *mode], data),
                    ([rust, "pool", lanes, str(runs), *mode], data),
                ]
                times = [[], [], []]
                memory = [0, 0, 0]
                for cycle in range(args.rounds):
                    for offset in range(len(commands)):
                        index = (cycle + offset) % len(commands)
                        cmd, stream = commands[index]
                        ns, retained = map(int, subprocess.check_output(cmd, input=stream).split())
                        times[index].append(ns)
                        memory[index] = max(memory[index], retained)
                swift_ns, rust_ns, pool_ns = map(median, times)
                swift_bytes, rust_bytes, pool_bytes = memory
                print(f"{scene} {width}x{height} {lanes} {swift_ns/1e6:.3f} {rust_ns/1e6:.3f} "
                      f"{pool_ns/1e6:.3f} {swift_ns/pool_ns:.2f} {swift_bytes} {rust_bytes} {pool_bytes}", flush=True)


if not args.replay:
    build_reference()
subprocess.run(["cargo", "build", "--release", "--locked", "--example", "raster_compare", "-p", "loom-raster-3d",
                "--target-dir", out / "target"], cwd=crate, check=True)
if args.replay:
    with args.replay.open("rb") as stream:
        subprocess.run([rust], stdin=stream, check=True)
else:
    with args.save.open("w+b") if args.save else tempfile.TemporaryFile(dir=out) as stream:
        strengths = ["1", "inf", "-inf", "nan", "-0", "0", "2"]
        subprocess.run([reference, "compare", str(args.cases), *strengths, "--padded-terrain", "--panel-limits"], stdout=stream, check=True)
        stream.seek(0)
        subprocess.run([rust], stdin=stream, check=True)
if args.bench:
    benchmark(args.bench)
