import Dispatch
import Foundation
@testable import Loom3D
import LoomSIMD

let red: UInt32 = 0xff0000ff
let green: UInt32 = 0xff00ff00
let white: UInt32 = 0xffffffff
let surface = RasterSurface3D(material: RasterSurface3D.unlit, roughness: 128, metalness: 0)

func triangle(_ a: F3, _ b: F3, _ c: F3, _ colors: [UInt32] = [white, white, white]) -> MeshData {
    var mesh = MeshData()
    let normal = F3(0, 0, 1)
    mesh.vertices = [Vertex3D(a, normal, colors[0]), Vertex3D(b, normal, colors[1]), Vertex3D(c, normal, colors[2])]
    mesh.indices = [0, 1, 2]
    return mesh
}

func record(_ name: String, width: Int = 64, height: Int = 64, view: SceneView3D = SceneView3D(), _ add: (SceneRaster3D) -> Void) {
    let raster = SceneRaster3D()
    precondition(raster.begin(view, width: width, height: height))
    add(raster)
    raster.finish()
    try! Data(raster.pixels).write(to: output.appendingPathComponent(name + ".rgba"))
    var hash: UInt64 = 14695981039346656037
    for byte in raster.pixels { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
    print("\(name) \(String(hash, radix: 16))")
}

func benchmark(_ count: Int, output: URL) {
    let mesh = Primitives.box()
    var view = SceneView3D()
    view.background = 0x800000ff
    let placements = (0..<24).map { index -> (M4, UInt32) in
        let x = Float(index % 6) * 0.42 - 1.05
        let y = Float(index / 6) * 0.42 - 0.63
        let z = Float(index % 7) * 0.08 + 0.2
        let color = index.isMultiple(of: 2) ? red : green
        return (M3D.trs(F3(x, y, z), .zero, F3(repeating: 0.55)), color)
    }
    for (width, height) in [(320, 180), (640, 360)] {
        var frame = RasterFrame3D()
        let lanes = (0..<count).map { _ in RasterLane3D() }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let block = width * RasterLane3D.bandHeight * 4
        var measures: [Double] = []
        for iteration in 0..<30 {
            let start = DispatchTime.now().uptimeNanoseconds
            frame.begin(view, width: width, height: height)
            for (transform, color) in placements { frame.add(mesh, transform, color: color, surface, view) }
            let image = frame
            let bands = image.bands.count
            for (i, lane) in lanes.enumerated() { lane.resize(width: width, bands: (bands - i + count - 1) / count, ascii: false) }
            if count == 1 {
                lanes[0].draw(image, bands: stride(from: 0, to: bands, by: 1))
            } else {
                DispatchQueue.concurrentPerform(iterations: count) { lane in
                    lanes[lane].draw(image, bands: stride(from: lane, to: bands, by: count))
                }
            }
            for band in 0..<bands {
                let from = band / count * block, to = band * block
                let length = min(block, pixels.count - to)
                pixels.replaceSubrange(to..<to + length, with: lanes[band % count].pixels[from..<from + length])
            }
            if iteration >= 5 { measures.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000) }
        }
        measures.sort()
        try! Data(pixels).write(to: output.appendingPathComponent("swift-\(width)x\(height)-\(count).rgba"))
        var hash: UInt64 = 14695981039346656037
        for byte in pixels { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        print("Swift \(width)x\(height) \(count) \(measures[12]) \(measures[23]) \(measures[measures.count - 1]) \(String(hash, radix: 16))")
    }
}

if CommandLine.arguments[1] == "bench" {
    benchmark(Int(CommandLine.arguments[2])!, output: URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: true))
    exit(0)
}

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

var ortho = SceneView3D()
ortho.viewProj = M3D.ortho(halfWidth: 2, halfHeight: 2, near: 0.1, far: 140) * M3D.lookAt(eye: F3(0, 0, 10), target: F3.zero)
ortho.background = 0x800000ff
record("box", view: ortho) {
    $0.add(Primitives.box(), M3D.trs(F3(0.03, 0, 0), .zero, F3(2, 2, 2)), color: green, surface, ortho)
}
record("cross", view: ortho) {
    $0.add(triangle(F3(-2, -2, -1), F3(2, -2, 1), F3(0, 2, 0)), M3D.identity, color: red, surface, ortho)
    $0.add(triangle(F3(-2, -2, 1), F3(2, -2, -1), F3(0, 2, 0)), M3D.identity, color: green, surface, ortho)
}

var perspective = SceneView3D()
perspective.viewProj = M3D.perspective(fovY: .pi / 2, aspect: 1, near: 0.1, far: 140)
record("clipping", view: perspective) {
    $0.add(triangle(F3(-0.3, -0.3, 0), F3(0.3, -0.3, 0), F3(0.3, 0.3, -0.2)), M3D.identity, color: red, surface, perspective)
    $0.add(triangle(F3(-0.3, -0.3, 0), F3(0.3, 0.3, -0.2), F3(-0.3, 0.3, -0.2)), M3D.identity, color: red, surface, perspective)
}

record("interpolated", width: 117, height: 93, view: perspective) {
    $0.add(triangle(F3(-0.8, -0.9, -1.0), F3(0.9, -0.7, -1.5), F3(0.1, 1.2, -1.6), [0x800102fa, 0xa005fc03, 0xe0f40807]), M3D.identity, color: white, surface, perspective)
}

record("huge", width: 129, height: 83, view: ortho) {
    $0.add(triangle(F3(-1e8, -1e8, 0), F3(1e8, -1e8, 0), F3(0, 1e8, 0)), M3D.identity, color: green, surface, ortho)
}

var randomState: UInt64 = 392
func sample() -> Float {
    randomState = randomState &* 6364136223846793005 &+ 1442695040888963407
    return Float(randomState >> 40) / Float(1 << 24)
}
func point() -> F3 { F3(sample() * 6 - 3, sample() * 6 - 3, 0.1 - sample() * 3) }
record("random", width: 129, height: 83, view: perspective) { raster in
    for _ in 0..<200 {
        let a = point(), b = point(), c = point()
        let color = 0xff000000 | UInt32(sample() * Float(1 << 24))
        raster.add(triangle(a, b, c), M3D.identity, color: color, surface, perspective)
    }
}

record("crossing-gradients", width: 137, height: 101, view: gradientView()) { raster in
    let view = gradientView()
    let transform = M3D.trs(F3(0.125, -0.125, 0.25), .zero, F3(1.25, 0.75, 0.5))
    raster.add(triangle(F3(-1.5, -1.25, 1), F3(1.25, -1.125, -1), F3(-0.25, 1.5, 0.25),
                        [0xff1818fc, 0xff28dc24, 0xffed281c]), transform, color: white, surface, view)
    raster.add(triangle(F3(-1.375, -1.0, -1), F3(1.5, -0.875, 1), F3(0.25, 1.625, -0.25),
                        [0xff306ca8, 0xffce7830, 0xff48dcf0]), transform, color: white, surface, view)
}

func gradientView() -> SceneView3D {
    var view = ortho
    view.background = 0xff201008
    return view
}
