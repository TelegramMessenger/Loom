import Foundation
@testable import Loom3D
import LoomSIMD

extension Data {
    mutating func word(_ x: UInt32) {
        var value = x.littleEndian
        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }

    mutating func count(_ x: Int) { word(UInt32(x)) }
    mutating func float(_ x: Float) { word(x.bitPattern) }
    mutating func vector(_ v: F3) { float(v.x); float(v.y); float(v.z) }
    mutating func vector(_ v: F4) { float(v.x); float(v.y); float(v.z); float(v.w) }

    mutating func matrix(_ m: M4) {
        let (a, b, c, d) = m.columns
        vector(a); vector(b); vector(c); vector(d)
    }
}

struct Draw {
    var mesh: MeshData
    var transform: M4 = M3D.identity
    var color: UInt32 = 0xffff_ffff
    var kind: UInt8 = 0
    var roughness: UInt8 = 128
    var metalness: UInt8 = 0
    var culls = true
    var flipsBack = false
    var style: UInt8 = 0
    var set: UInt8 = 0

    func add(to raster: SceneRaster3D, _ view: SceneView3D) {
        var surface = RasterSurface3D(material: kind, roughness: roughness, metalness: metalness)
        (surface.culls, surface.flipsBack) = (culls, flipsBack)
        (surface.asciiStyle, surface.asciiSet) = (style, set)
        raster.add(mesh, transform, color: color, surface, view)
    }

    func write(to data: inout Data, previous: MeshData?) {
        data.matrix(transform)
        data.word(color)
        data.append(contentsOf: [kind, roughness, metalness, culls ? 1 : 0, flipsBack ? 1 : 0, style, set])
        if let previous, previous.vertices == mesh.vertices, previous.indices == mesh.indices {
            data.append(1)
            return
        }
        data.append(0)
        data.count(mesh.vertices.count)
        for v in mesh.vertices {
            data.vector(v.position)
            data.vector(MeshEntry.unpackedNormal(v.normal))
            data.word(v.color)
        }
        data.count(mesh.indices.count)
        for index in mesh.indices { data.word(index) }
    }
}

struct Picture {
    var width: Int
    var height: Int
    var view: SceneView3D
    var draws: [Draw] = []

    func paint(_ raster: SceneRaster3D) {
        precondition(raster.begin(view, width: width, height: height))
        for draw in draws { draw.add(to: raster, view) }
        raster.finish()
    }

    func write(to data: inout Data) {
        data.count(width)
        data.count(height)
        data.word(view.background)
        data.append(view.ascii ? 1 : 0)
        data.vector(view.eye)
        data.matrix(view.viewProj)
        data.count(draws.count)
        var previous: MeshData?
        for draw in draws {
            draw.write(to: &data, previous: previous)
            previous = draw.mesh
        }
    }

    func send(_ raster: SceneRaster3D) {
        paint(raster)
        var data = Data()
        write(to: &data)
        data.append(contentsOf: raster.pixels)
        for z in raster.asciiDepth { data.float(z) }
        for info in raster.asciiInfo { data.append(contentsOf: [info.x, info.y, info.z, info.w]) }
        for value in raster.asciiSets { data.vector(value) }
        for value in raster.asciiTints { data.vector(value) }
        var size = Data()
        size.count(data.count)
        FileHandle.standardOutput.write(size)
        FileHandle.standardOutput.write(data)
    }
}

struct Random {
    var state: UInt64 = 7

    mutating func word() -> UInt32 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return UInt32(state >> 32)
    }

    mutating func next() -> Float { Float(word() >> 8) / 16_777_216 }
    mutating func signed(_ reach: Float) -> Float { (next() * 2 - 1) * reach }
}

func camera(_ eye: F3, aspect: Float = 1, size: Float? = nil, fov: Float = 60, target: F3 = .zero) -> SceneView3D {
    var camera = SceneCamera3D(), view = SceneView3D()
    if let size { (camera.ortho, camera.size) = (true, size) }
    let lens = camera.projection(distance: simd_length(eye - target), aspect: aspect, fov: fov)
    view.viewProj = lens * M3D.lookAt(eye: eye, target: target)
    view.eye = eye
    return view
}

func triangle(_ a: F3, _ b: F3, _ c: F3) -> MeshData {
    var mesh = MeshData()
    mesh.vertices = [a, b, c].map { Vertex3D($0, F3(0, 0, 1), 0xffff_ffff) }
    mesh.indices = [0, 1, 2]
    return mesh
}

func geometry(_ send: (Picture) -> Void) {
    let red: UInt32 = 0xff00_00ff, green: UInt32 = 0xff00_ff00
    let box = Primitives.box(), ortho = camera(F3(0, 0, 10), size: 4)
    let near = Draw(mesh: box, transform: M3D.trs(F3(0.5, 0, 2), .zero, F3(repeating: 1)), color: green)
    let far = Draw(mesh: box, transform: M3D.trs(F3(0, 0, -2), .zero, F3(2, 2, 1)), color: red)
    for draws in [[near, far], [far, near]] { send(Picture(width: 64, height: 64, view: ortho, draws: draws)) }
    for size: Float in [4, 8, 16] {
        send(Picture(width: 256, height: 128, view: camera(ortho.eye, aspect: 2, size: size), draws: [Draw(mesh: box, color: red)]))
    }
    let lens = camera(.zero, fov: 90, target: F3(0, 0, -5))
    for distance: Float in [2, 4, 8] {
        let move = M3D.trs(F3(0, 0, -distance - 1), .zero, F3(repeating: 2))
        send(Picture(width: 64, height: 64, view: lens, draws: [Draw(mesh: box, transform: move, color: red)]))
    }
    for z: Float in [-129, -131] {
        let move = M3D.trs(F3(0, 0, z), .zero, F3(repeating: 1))
        send(Picture(width: 64, height: 64, view: ortho, draws: [Draw(mesh: box, transform: move, color: red)]))
    }
    for (a, b) in [(Float(0.09), Float(0.09)), (0.11, 0.11), (0, 0.2)] {
        let left = triangle(F3(-0.3, -0.3, -a), F3(0.3, -0.3, -a), F3(0.3, 0.3, -b))
        let right = triangle(F3(-0.3, -0.3, -a), F3(0.3, 0.3, -b), F3(-0.3, 0.3, -b))
        send(Picture(width: 64, height: 64, view: lens, draws: [Draw(mesh: left), Draw(mesh: right)]))
    }
    let plane = Draw(mesh: Primitives.plane(), transform: M3D.trs(.zero, .zero, F3(200, 1, 200)), color: green)
    send(Picture(width: 64, height: 64, view: camera(F3(0, 1, 0), target: F3(0, 1, -5)), draws: [plane]))
    let crossing = [Draw(mesh: triangle(F3(-2, -2, -1), F3(2, -2, 1), F3(0, 2, 0)), color: red),
                    Draw(mesh: triangle(F3(-2, -2, 1), F3(2, -2, -1), F3(0, 2, 0)), color: green)]
    var gradient = triangle(F3(-2, -2, 0), F3(6, -2, 0), F3(-2, 6, 0))
    (gradient.vertices[0].color, gradient.vertices[1].color, gradient.vertices[2].color) = (0xff00_0000, red, green)
    for ascii in [false, true] {
        var view = ortho
        view.ascii = ascii
        for draws in [crossing, [Draw(mesh: gradient)]] { send(Picture(width: 64, height: 64, view: view, draws: draws)) }
        for (width, height, bg) in [(1, 1, red), (1, 32, 0), (32, 1, green), (37, 90, 0x8000_00ff), (90, 37, 0), (400, 330, green), (457, 439, 0xffff_ffff)] {
            view.background = bg
            send(Picture(width: width, height: height, view: view))
            send(Picture(width: width, height: height, view: view, draws: [near, far]))
        }
        for value: Float in [.nan, .infinity, -.infinity, 1e30, -1e30, 0] {
            let degenerate = triangle(F3(value, 0, 0), F3(0, 1, 0), .zero)
            send(Picture(width: 8, height: 8, view: view, draws: [Draw(mesh: degenerate, culls: false)]))
        }
    }
    var ascii = SceneView3D()
    ascii.ascii = true
    ascii.eye = F3(0, 0, 8.25)
    ascii.background = 0x8000_00ff
    let tiny = Draw(mesh: triangle(F3(-0.125, -0.125, 0.25), F3(0.125, -0.125, 0.25), F3(0, 0.125, 0.25)), color: green, style: 3)
    let large = Draw(mesh: triangle(F3(-1, -1, 0.75), F3(1, -1, 0.75), F3(0, 1, 0.75)), color: red)
    for draws in [[tiny, large], [large, tiny], []] { send(Picture(width: 1, height: 1, view: ascii, draws: draws)) }
    ascii.viewProj = M4(columns: (F4(1, 0, 0, 0), F4(0, 1, 0, 0), F4(0, 0, -1, -1), F4(0, 0, -1, 0)))
    var slope = triangle(F3(-2, -2, -2), F3(2, -2, -2), F3(0, 8, -8))
    slope.vertices[0].normal = 127
    slope.vertices[1].normal = 127
    slope.vertices[2].normal = 127 << 8
    send(Picture(width: 1, height: 1, view: ascii, draws: [Draw(mesh: slope)]))
}

func randomScene(_ i: Int, _ random: inout Random) -> Picture {
    let width = 1 + Int(random.word() % 45), height = 1 + Int(random.word() % 47)
    let eye = F3(random.signed(2), random.signed(2), 3 + random.next() * 4)
    var view = camera(eye, aspect: Float(width) / Float(height), size: i % 3 == 0 ? 4 : nil)
    view.background = random.word()
    view.ascii = i % 4 == 0
    var picture = Picture(width: width, height: height, view: view)
    for j in 0..<Int(random.word() % 12) {
        func point() -> F3 { F3(random.signed(3), random.signed(3), random.signed(6)) }
        var mesh = triangle(point(), point(), point())
        if j % 3 == 1 {
            for k in mesh.vertices.indices {
                mesh.vertices[k].color = random.word()
                mesh.vertices[k].normal = random.word() & 0x00ff_ffff
            }
        }
        if j == 4 && i % 9 == 0 { mesh = Primitives.box() }
        let transform = M3D.trs(point() * 0.1, point() * 15, F3(1 + random.signed(0.8), 1, 1))
        let draw = Draw(mesh: mesh, transform: transform, color: random.word(), culls: j.isMultiple(of: 2),
                        flipsBack: j.isMultiple(of: 3), style: UInt8(j % 8))
        picture.draws.append(draw)
    }
    return picture
}

func workload(width: Int, height: Int, heavy: Bool) -> Picture {
    var view = camera(F3(1, 2, 5), aspect: Float(width) / Float(height))
    view.background = 0xff40_2010
    let box = Primitives.box()
    var scene = Picture(width: width, height: height, view: view)
    if heavy {
        let ball = Primitives.sphere(segments: 16, rings: 12)
        var random = Random(state: 21)
        for z in 0..<3 {
            for y in -3...3 {
                for x in -5...5 {
                    let position = F3(Float(x) * 0.78, Float(y) * 0.78, Float(z) - 1)
                    let transform = M3D.trs(position, .zero, F3(repeating: 0.75))
                    scene.draws.append(Draw(mesh: ball, transform: transform, color: random.word() | 0xff00_0000))
                }
            }
        }
    } else {
        for x in -1...1 {
            let pose = M3D.trs(F3(Float(x) * 1.65, 0, 0), F3(20, 30, 0), F3(repeating: 1.4))
            scene.draws.append(Draw(mesh: box, transform: pose, color: [0xffcc_6600, 0xff11_ff22, 0xff22_3388][x+1]))
        }
    }
    return scene
}

let raster = SceneRaster3D()
let args = Array(CommandLine.arguments.dropFirst())
if args.first == "compare" {
    geometry { $0.send(raster) }
    var random = Random()
    for i in 0..<(Int(args[1]) ?? 0) { randomScene(i, &random).send(raster) }
} else {
    let picture = workload(width: Int(args[1])!, height: Int(args[2])!, heavy: args[3] == "heavy")
    #if FORCE_LANES
    raster.forcedLanes = Int(args[4])
    #endif
    if args.first == "scene" {
        picture.send(raster)
    } else {
        let runs = Int(args[5])!
        for _ in 0..<3 { picture.paint(raster) }
        var times: [UInt64] = []
        for _ in 0..<runs {
            let start = DispatchTime.now().uptimeNanoseconds
            picture.paint(raster)
            times.append(DispatchTime.now().uptimeNanoseconds - start)
        }
        print(times.sorted()[runs / 2], raster.bytes)
    }
}
