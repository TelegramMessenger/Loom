import Foundation
@testable import Loom3D
@testable import LoomCore
import LoomSIMD
import LoomModelPayload

func window(_ width: Int, _ height: Int, _ lanes: Int) -> SceneDriver3D {
    let driver = SceneDriver3D(trust: .app)
    driver.core.size = CGSize(width: width, height: height)
    driver.core.config.camera.position = F3(1, 1.5, 5)
    driver.core.config.shadows.enabled = false
    driver.updateWorld()
    driver.raster.forcedLanes = lanes
    return driver
}

func object(_ number: Int, _ mesh: MeshEntry, _ transform: M4, _ color: UInt32, _ kind: UInt8) -> Node3D {
    let n = Node3D(Element(node: Int32(number), kind: .rect, scope: .empty))
    n.become(.mesh, mesh)
    n.hasBounds = true
    n.lo = mesh.lo
    n.hi = mesh.hi
    n.world = transform
    n.instance = transform
    n.material = kind
    n.color = color
    return n
}

func asset() throws -> Model3DAsset {
    typealias Payload = ModelPreviewPayload
    let sphere = Primitives.sphere(segments: 32, rings: 20)
    var points: [Float] = [], normals: [Float] = []
    for v in sphere.vertices {
        points += [v.x, v.y, v.z]
        let n = MeshEntry.unpackedNormal(v.normal)
        normals += [n.x, n.y, n.z]
    }
    let mesh = Payload.Mesh(positions: points, normals: normals, texcoords: [], indices: sphere.indices, material: 0)
    let material = Payload.Material(color: F4(0.3, 0.8, 0.7, 1), metalness: 0, roughness: 1, texture: -1,
                                    lighting: .lambert, isDoubleSided: false)
    return try Model3DAsset(id: "sphere", payload: Payload(meshes: [mesh], materials: [material], textures: []))
}

func peak() -> Int {
    guard let status = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8),
          let line = status.split(separator: "\n").first(where: { $0.hasPrefix("VmHWM:") }) else { return 0 }
    return Int(line.split(whereSeparator: { $0.isWhitespace })[1]) ?? 0
}

func measure(_ name: String, _ width: Int, _ height: Int, _ lanes: Int, _ count: Int) throws {
    let driver = window(width, height, lanes)
    let box = MeshEntry(Primitives.box())
    let model = name == "models" ? try asset() : nil
    for i in 0..<6 {
        let place = F3(Float(i % 3 - 1) * 1.4, Float(i / 3) * 1.4 - 0.7, 0)
        let transform = M3D.trs(place, F3(10, Float(i * 17), 5), F3(repeating: 1.1))
        let n = object(i, box, transform, 0xff48_aab4 + UInt32(i * 0x151000), 0)
        if let model {
            n.become(.model)
            n.modelAsset = model
            n.lo = model.lo
            n.hi = model.hi
        }
        driver.scene.nodes.append(n)
    }
    var elapsed: [Double] = [], firstPeak = 0
    for i in 0...count {
        driver.core.config.camera.position.x = 1 + Float(i) * 0.025
        driver.needsDraw = true
        let start = DispatchTime.now().uptimeNanoseconds
        let ok = driver.draw(width: width, height: height)
        elapsed.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
        precondition(ok && driver.pixels.count == width * height * 4)
        if i == 0 { firstPeak = peak() }
        if count == 0 { FileHandle.standardOutput.write(Data(driver.pixels)) }
    }
    if count > 0 {
        let high = peak()
        precondition(driver.pixels.contains { $0 != 0 })
        print(elapsed[0], elapsed.dropFirst().sorted()[count / 2], firstPeak, high)
    }
}

func compareDriver(_ count: Int) {
    var random = Random()
    let raster = SceneRaster3D()
    func output(_ picture: Picture) {
        picture.paint(raster)
        var frame = Data(raster.pixels)
        raster.asciiDepth.withUnsafeBytes { frame.append(contentsOf: $0) }
        raster.asciiInfo.withUnsafeBytes { frame.append(contentsOf: $0) }
        raster.asciiSets.withUnsafeBytes { frame.append(contentsOf: $0) }
        raster.asciiTints.withUnsafeBytes { frame.append(contentsOf: $0) }
        FileHandle.standardOutput.write(frame)
    }
    geometry(output)
    lighting(output)
    denseGeometry(output)
    for i in 0..<count {
        let picture = randomScene(i, &random)
        output(picture)
        let driver = window(picture.width, picture.height, 1)
        driver.core.config.camera.position = picture.view.eye
        for (j, draw) in picture.draws.enumerated() {
            driver.scene.nodes.append(object(j, MeshEntry(draw.mesh), draw.transform, draw.color, draw.kind))
        }
        precondition(driver.draw(width: picture.width, height: picture.height))
        FileHandle.standardOutput.write(Data(driver.pixels))
    }
}

func runDriver() throws {
    let parameters = Array(CommandLine.arguments.dropFirst())
    if parameters.count == 1 {
        compareDriver(Int(parameters[0])!)
    } else {
        try measure(parameters[0], Int(parameters[1])!, Int(parameters[2])!, Int(parameters[3])!, Int(parameters[4])!)
    }
}
