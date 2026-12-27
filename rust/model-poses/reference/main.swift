import Foundation
import LoomModelPayload
import LoomSIMD

final class CharacterRig3D {
    func apply(to player: AnimationPlayer3D) {}
}

let arguments = CommandLine.arguments
let input = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
let only = arguments.count > 2 ? arguments[2] : nil
var offset = 0
var lines: [String] = []

struct Words {
    var list: [UInt32] = []
    mutating func add(_ v: Int) { list.append(UInt32(truncatingIfNeeded: v)) }
    mutating func add(_ v: Bool) { list.append(v ? 1 : 0) }
    mutating func add(_ v: Float) { list.append(v.isNaN ? 0x7FC0_0000 : v.bitPattern) }
    mutating func add(_ v: F3) { add(v.x); add(v.y); add(v.z) }
    mutating func add(_ v: F4) { add(v.x); add(v.y); add(v.z); add(v.w) }
    mutating func add(_ v: M4) { add(v.columns.0); add(v.columns.1); add(v.columns.2); add(v.columns.3) }
    mutating func add(_ vertices: [ModelVertex3D]) {
        for v in vertices {
            for f in [v.px, v.py, v.pz, v.u, v.nx, v.ny, v.nz, v.v, v.w0, v.w1, v.w2, v.w3] { add(f) }
            for j in [v.j0, v.j1, v.j2, v.j3] { add(Int(j)) }
            list.append(v.pad0)
            list.append(v.pad1)
        }
    }
}

func show(_ label: String, _ fill: (inout Words) -> Void) {
    var words = Words()
    fill(&words)
    if only != nil {
        lines.append(label + " " + words.list.map { String($0, radix: 16) }.joined(separator: " "))
        return
    }
    var hash: UInt64 = 0xCBF2_9CE4_8422_2325
    for w in words.list { hash = (hash ^ UInt64(w)) &* 0x100_0000_01B3 }
    lines.append("\(label) \(words.list.count) \(String(hash, radix: 16))")
}

func block() -> Data {
    let size = input[offset ..< offset + 4].enumerated().reduce(0) { $0 | Int($1.element) << ($1.offset * 8) }
    defer { offset += 4 + size }
    return Data(input[offset + 4 ..< offset + 4 + size])
}

func number(_ text: Substring) -> Float? { UInt32(text, radix: 16).map(Float.init(bitPattern:)) }

func run(_ name: String, _ payload: Data, _ steps: String) {
    guard let asset = try? Model3DAsset(id: name, data: payload) else {
        lines.append("\(name) refused")
        return
    }
    for (i, s) in asset.submeshes.enumerated() {
        show("\(name) submesh\(i)") {
            $0.add(s.vertices)
            for index in s.indices { $0.add(Int(index)) }
            $0.add(s.lo)
            $0.add(s.hi)
            $0.add(s.triangles)
            $0.add(s.materialIndex)
            $0.add(s.isSkinned)
            $0.add(s.hasCards)
        }
    }
    show("\(name) bounds") { $0.add(asset.bindLo); $0.add(asset.bindHi); $0.add(asset.lo); $0.add(asset.hi) }
    show("\(name) clips") { for clip in asset.clips { $0.add(clip.duration) } }
    for i in 0 ..< (asset.skeleton?.joints.count ?? 0) {
        guard let part = asset.part(named: "j\(i)") else { continue }
        show("\(name) part\(i)") {
            for piece in part.pieces { $0.add(piece.submesh); $0.add(piece.indexStart); $0.add(piece.indexCount) }
            $0.add(part.joint)
            $0.add(part.triangles)
            $0.add(part.lo)
            $0.add(part.hi)
        }
    }
    let player = AnimationPlayer3D(asset: asset)
    for (at, line) in steps.split(separator: "\n").enumerated() {
        let f = line.split(separator: " ")
        let label = "\(name) \(at) \(f[0])"
        switch f[0] {
        case "play": player.play(clip: String(f[1]), loop: f[2] == "1", blend: number(f[3])!, speed: number(f[4]), startTime: number(f[5]))
        case "stop": player.stop()
        case "speed": player.setSpeed(number(f[1])!)
        case "time": player.setTime(number(f[1])!)
        case "walk": player.setLocomotionBlend(clip: Int(f[1])!, weight: number(f[2])!)
        case "advance": player.advance(dt: number(f[1])!)
        case "layers":
            var layers: [AnimationLayer3D] = []
            for i in stride(from: 1, to: f.count, by: 6) {
                let joint: String? = f[i + 2] == "-" ? nil : String(f[i + 2])
                let sync = f[i + 3] == "1", loop = f[i + 4] == "1", additive = f[i + 5] == "1"
                layers.append(AnimationLayer3D(clip: String(f[i]), weight: number(f[i + 1])!, joint: joint, sync: sync, loop: loop, additive: additive))
            }
            player.setLayers(layers)
        case "pose":
            player.evaluatePose()
            show(label) {
                for i in player.localT.indices { $0.add(player.localT[i]); $0.add(player.localR[i]); $0.add(player.localS[i]) }
                for m in player.globalPose { $0.add(m) }
                for m in player.skinMatrices { $0.add(m) }
                for i in asset.submeshes.indices { for w in player.morphWeights(submesh: i) { $0.add(w) } }
            }
        case "morph":
            for i in asset.submeshes.indices {
                show("\(label)\(i)") { if let mesh = player.morphed(submesh: i) { $0.add(mesh.vertices) } }
            }
        case "bounds":
            let mask = Int(f[1])!
            let hidden = Set(asset.submeshes.indices.filter { mask >> $0 & 1 == 1 }.map { ObjectIdentifier(asset.submeshes[$0]) })
            show(label) { if let box = asset.posedBounds(player.skinMatrices, hidden: hidden) { $0.add(box.0); $0.add(box.1) } }
        default: fatalError(String(line))
        }
        show("\(label) state") {
            $0.add(player.clipIndex)
            $0.add(player.time)
            $0.add(player.speed)
            $0.add(player.loop)
            $0.add(player.playing)
            $0.add(player.isBlending)
            $0.add(player.isActive)
        }
    }
}

while offset < input.count {
    let name = String(decoding: block(), as: UTF8.self), payload = block(), steps = String(decoding: block(), as: UTF8.self)
    if only == nil || only == name { run(name, payload, steps) }
}
try (lines.joined(separator: "\n") + "\n").data(using: .utf8)!.write(to: URL(fileURLWithPath: arguments[1] + ".swift.txt"))
