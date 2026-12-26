import Dispatch
import Foundation
import Loom2DCore

struct Bench {
    var world = P2World()
    var bodies: [Int32] = []
    var times: [UInt32] = []

    mutating func run(_ op: WorldCommand, _ input: inout Input) throws {
        switch op {
        case .world:
            world = P2World(input.settings())
        case .body:
            bodies.append(world.createBody(try input.body()))
        case .ground:
            bodies.append(world.groundBody)
        case .shape:
            let body = input.reference(bodies), def = input.shape()
            world.addShape(body, try input.geometry(), def)
        case .joint:
            world.createJoint(try input.joint(bodies))
        case .step:
            let dt = input.f32(), substeps = Int(input.i32())
            let start = DispatchTime.now().uptimeNanoseconds
            world.step(dt, substeps: substeps)
            times.append(UInt32(DispatchTime.now().uptimeNanoseconds - start))
        default:
            throw ScriptError.badDefinition
        }
    }

    var report: [UInt32] {
        var words = [UInt32(times.count)] + times + [UInt32(world.memoryBytes / 1024), UInt32(world.contactCount)]
        for id in bodies {
            let p = world.position(id)
            words += [p.x.bitPattern, p.y.bitPattern, world.angle(id).bitPattern]
        }
        return words.map(\.littleEndian)
    }
}

guard CommandLine.arguments.count == 3 else { throw ScriptError.badDefinition }
let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let words = data.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
var bench = Bench()
var offset = 0
while offset < words.count {
    guard let op = WorldCommand(rawValue: words[offset]) else { throw ScriptError.badRecord(offset) }
    let end = offset + 2 + Int(words[offset + 1])
    var input = Input(words: words[(offset + 2)..<end])
    try bench.run(op, &input)
    guard !input.truncated, input.words.isEmpty else { throw ScriptError.badRecord(offset) }
    offset = end
}
try bench.report.withUnsafeBufferPointer { Data(buffer: $0) }.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
