from frame_reference import extend
from effect_reference import extend as effects
from collider_reference import extend as colliders
import argparse
import os
import platform
import random
import struct
import shutil
import sys
import subprocess
from pathlib import Path

crate = Path(__file__).resolve().parent
last_swift = "4c03cdd225645f379c66cf796f33039265b69527"
parser = argparse.ArgumentParser()
parser.add_argument("out", type=Path)
parser.add_argument("--cases", type=int, default=2000)
parser.add_argument("--reuse-swift", action="store_true")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(exist_ok=True, parents=True)
swift = out / "scene-swift"
rust = out / "target/release/examples/scene_compare"


def source(name, start="", end=""):
    text = subprocess.check_output(["git", "show", f"{last_swift}:Sources/{name}.swift"], cwd=crate, encoding="utf-8")
    if start:
        text = text[text.index(start):]
    if end:
        text = text[:text.index(end)]
    return "\n".join(line for line in text.splitlines() if not line.startswith("import Loom")) + "\n"


def portable(name, *parts):
    return source("Loom2D/Portable/" + name, *parts)


def reference():
    code = "#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\n" + source("LoomWorkers/PhysicsBuffer") + "typealias P2Buffer = PhysicsBuffer\n" + source("LoomGame/Tilemap") + source("LoomGame/Sprites") + source("LoomGame/PixelArt")
    code += portable("Tiles2D", "", "extension P2World")
    code += portable("GamePictures2D", "", "extension LoomPhysicsSimulation")
    code += r"""
enum LoomGameRules2D {
    struct Tilemap {
        var map: LoomTilemap
        var origin = CGPoint.zero
        var scale: Float = 1
        var draw: Set<String>?
        var atlasKeys: [String] = []
        var changes: [Int]
        var layout: P2TileLayout { P2TileLayout(map, origin: origin, scale: scale) }
    }
}
func rect(_ r: CGRect?) -> String {
    guard let r else { return "-" }
    return [r.origin.x,r.origin.y,r.size.width,r.size.height].map { String(Double($0).bitPattern) }.joined(separator: " ")
}
func bytes(_ image: LoomGamePixels?) -> String {
    guard let image else { return "-" }
    let hex = Array("0123456789abcdef".utf8)
    return String(decoding: image.bytes.flatMap { [hex[Int($0 >> 4)], hex[Int($0 & 15)]] }, as: UTF8.self)
}
func answer(_ op: Substring, _ a: [Int]) -> String {
    func f(_ i: Int) -> Float { Float(bitPattern: UInt32(truncatingIfNeeded: a[i])) }
    func d(_ i: Int) -> Double { Double(bitPattern: UInt64(bitPattern: Int64(a[i]))) }
    switch op {
    case "r":
        return rect(P2Atlas.unitRect((a[0],a[1],a[2],a[3]),width:a[4],height:a[5]))
    case "l":
        let map = LoomTilemap(width:a[0],height:a[1],tileWidth:a[2],tileHeight:a[3])
        let l = P2TileLayout(map,origin:CGPoint(x:d(4),y:d(5)),scale:f(6))
        let v = CGRect(x:d(7),y:d(8),width:d(9),height:d(10))
        let p = v.origin
        let ranges = l.chunks(in:v).map { "\($0.x) \($0.y) \($0.z) \($0.w)" } ?? "-"
        let tile = l.tile(at:p).map { "\($0.x) \($0.y)" } ?? "-"
        let cell = l.cell(at:p).map { "\($0.x) \($0.y)" } ?? "-"
        return "\(ranges) \(tile) \(cell)"
    case "p":
        let atlas = LoomGamePixels(width:8,height:4,bytes:(0..<128).map { UInt8(truncatingIfNeeded: ($0 &* 37) &+ a[0]) })
        let part = LoomPixelRect(x:a[1],y:a[2],width:a[3],height:a[4])
        if a[7] < 0 { return bytes(atlas?.scaled(part,width:a[5],height:a[6],flipped:a[7] == -1)) }
        let set = LoomTileset(image:"a",tileWidth:4,tileHeight:4,columns:2,tileCount:2)
        let layers = (0..<2).map { i in
            LoomTileLayer(name:"g",width:4,height:3,gids:(0..<12).map { UInt32(truncatingIfNeeded:a[10+i*12+$0]) },opacity:f(8+i))
        }
        let map = LoomTilemap(width:4,height:3,tileWidth:4,tileHeight:4,tilesets:[set],layers:layers)
        let t = LoomGameRules2D.Tilemap(map:map,changes:[1])
        let pic = LoomTilemapPicture(t,visible:CGRect(x:0,y:0,width:16,height:12),arts:[:])
        return bytes(pic.pixels(of:pic.chunks[0],part,width:a[5],height:a[6],atlases:[a[7] == 0 ? nil : atlas]))
    default: return "?"
    }
}
while let line = readLine() {
    let fields = line.split(separator:" ")
    if let op = fields.first { print(answer(op,fields.dropFirst().compactMap { Int($0) })) }
}
"""
    return colliders(effects(extend(code, source, portable), source, portable), source, portable)


def bits(x):
    return struct.unpack("q", struct.pack("d", x))[0]


def single(x):
    return struct.unpack("I", struct.pack("f", x))[0]


def cases():
    rng = random.Random(9204)
    edge = [0., -0., 1., -1., float("nan"), float("inf"), -float("inf"), 1e-35, 1e35]
    integers = [0, -1, 1, 2**63-1, -2**63, 16, 8]
    yield "r", 8, 0, 8, 8, 16, 8
    clock_rng = random.Random(8141)
    for start in edge + [1.]:
        for clock in edge + [start + t for t in (0.06, 0.12, 0.12000000001)]:
            yield "n", bits(start), bits(clock)
    for _ in range(1024):
        start = clock_rng.uniform(-10, 20)
        yield "n", bits(start), bits(start + clock_rng.uniform(-0.12, 0.12))
    for n in integers:
        for i in range(6):
            a = [0, 0, 1, 1, 8, 8]
            a[i] = n
            yield "r", *a
    for i, dt in enumerate(edge + [rng.random() for _ in range(100)]):
        yield "s", bits(dt), i
        yield "b", i % 5, (i % 8) << 29 | (i % 3), single(max(0.01, rng.random()*64)), single(1+rng.random()*100)
        yield "e", i+1, i%13, i%2, i%84, single(dt)
        yield "v", bits(dt), bits(rng.uniform(-100,100)), bits(200.), bits(90.), single(rng.choice([0.1,1.,2.,8.])), bits(rng.random()), bits(rng.random())
    for i in range(args.cases):
        def number(value):
            return rng.choice(edge) if rng.randrange(8) == 0 else value
        yield "l", rng.randint(1, 1000), rng.randint(1, 1000), rng.randint(1, 64), rng.randint(1, 64), bits(number(rng.random())), bits(number(rng.random())), single(number(rng.random()*4)), bits(number(rng.uniform(-500, 5000))), bits(number(rng.uniform(-500, 5000))), bits(number(rng.uniform(-400, 1500))), bits(number(rng.uniform(-350, 1000)))
        flip = rng.choice([-2, -1]) if i % 5 == 0 else int(i % 19 != 0)
        part = [0, 0, 8, 4] if flip < 0 else [rng.randint(-3, 8), rng.randint(-3, 8), rng.randint(0, 18), rng.randint(0, 16)]
        yield "p", rng.getrandbits(63), *part, rng.randint(0, 36), rng.randint(0, 32), flip, single(number(rng.random())), single(number(rng.random())), *(rng.choice([0, 1, 2, 3]) | rng.randrange(8) << 29 for _ in range(24))


negative_nans = {b"4290772992": b"2143289344", b"18444492273895866368": b"9221120237041090560"}
if platform.machine().lower() not in ("x86_64", "amd64"):
    negative_nans = {}


def words(line):
    return line and [negative_nans.get(word, word) for word in line.split(b" ")]


def compare(rows):
    data = "".join(" ".join(map(str, row)) + "\n" for row in rows).encode()
    outputs = [subprocess.check_output([p], input=data).splitlines() for p in (swift, rust)]
    for i, row in enumerate(rows):
        a, b = (lines[i] if i < len(lines) else None for lines in outputs)
        if a is None or words(a) != words(b):
            raise SystemExit(f"input {row}\nSwift {a!r}\nRust {b!r}")
    if any(len(lines) != len(rows) for lines in outputs):
        raise SystemExit("unexpected output count")


if not args.reuse_swift:
    main = out / "main.swift"
    main.write_text(reference())
    swift_args = ["-O", "-wmo", "-package-name", "loom", main, "-o", swift]
    if os.environ.get("FW_SLOT"):
        sys.dont_write_bytecode = True
        sys.path.insert(0, str(Path(shutil.which("fw")).resolve().parent))
        from fwlib import build, slots
        build.heavy(slots.current(), ["swiftc", *swift_args], "scene-reference", cwd=out)
    else:
        subprocess.run([os.environ.get("SWIFTC", "swiftc"), *swift_args], check=True, cwd=out)
subprocess.run(["cargo", "build", "--release", "-j", "5", "--target-dir", out / "target", "--example", "scene_compare"], cwd=crate, check=True)
rows = list(cases())
for start in range(0, len(rows), 256):
    compare(rows[start:start+256])
print(f"{len(rows)} equal cases")
