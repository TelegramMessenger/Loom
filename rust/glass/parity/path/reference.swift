import Foundation
import LoomCore

typealias SDF = MetalGlassPathSDF

func bits(_ value: Double) -> String { String(value.bitPattern, radix: 16) }
func bits(_ value: Float) -> String { String(value.bitPattern, radix: 16) }
func flag(_ value: Bool) -> String { value ? "1" : "0" }

var inputs = ""
var results = ""
func record(_ input: [String], _ result: [String]) {
    inputs += input.joined(separator: " ") + "\n"
    results += (result.isEmpty ? "-" : result.joined(separator: " ")) + "\n"
}

func path(_ steps: [SDF.Step], tolerance: Double, limit: Int, scale: Double, stop: Int) {
    let encoded = steps.flatMap { step -> [String] in
        switch step {
        case let .move(p): return ["m"] + p.map(bits)
        case let .line(p): return ["l"] + p.map(bits)
        case let .quad(b, c): return ["q"] + (b + c).map(bits)
        case let .cubic(b, c, d): return ["c"] + (b + c + d).map(bits)
        case .close: return ["z"]
        }
    }
    let segments = SDF.segments(steps, tolerance: tolerance, limit: limit)
    let crossings = segments.flatMap { SDF.intersections($0, stoppingAt: stop) }
    let fillable = SDF.fillable(steps, scale: scale)
    record(["path", bits(tolerance), String(limit), bits(scale), String(stop)] + encoded,
           [flag(fillable), crossings.map(String.init) ?? "-"] + (segments?.map(bits) ?? ["-"]))
}

func geometry(_ box: [Double], _ side: Double, _ spacing: Double, _ scale: Double) {
    for dark in [false, true] {
        let rect = SDF.imageRect(box: box, dark: dark)
        let group = SDF.groupImageRect(box: box, m: side, spacing: spacing, dark: dark)
        let dimensions = SDF.pixelSize(width: box[2], height: box[3], scale: scale)
        let output = [bits(SDF.margin(m: side, dark: dark)), bits(SDF.groupClamp(m: side, spacing: spacing, dark: dark))]
            + rect.map(bits) + group.map(bits) + [flag(SDF.usable(box))]
            + (dimensions.map { [String($0.width), String($0.height)] } ?? ["-"])
        record(["geometry", flag(dark), bits(side), bits(spacing), bits(scale)] + box.map(bits), output)
    }
}

func half(_ values: [Float]) {
    record(["half"] + values.map(bits), SDF.halves(values).map { String($0, radix: 16) })
}

func work(_ width: Int, _ height: Int, _ count: Int) {
    record(["work", String(width), String(height), String(count)],
           [flag(SDF.affordable(width: width, height: height, segments: count))]
           + SDF.jumps(width: width, height: height).map(String.init))
}

func crossings(_ values: [Float], stop: Int) {
    record(["crossings", String(stop)] + values.map(bits),
           [SDF.intersections(values, stoppingAt: stop).map(String.init) ?? "-"])
}

let ordinary: [SDF.Step] = [.move([3, 40]), .quad([60, -20], [90, 75]), .cubic([90, -1], [-15, 4], [140, 10]), .close]
let bow: [SDF.Step] = [.move([0, 0]), .line([10, 10]), .line([10, 0]), .line([0, 10])]
for tolerance in [0.02, 0.1, 0.0, -0.1, .infinity, .nan] {
    for limit in [0, 1, 20, 2048] {
        path(ordinary, tolerance: tolerance, limit: limit, scale: 2, stop: 1000)
        path(bow, tolerance: tolerance, limit: limit, scale: 0, stop: 0)
    }
}
path([], tolerance: 0.02, limit: 2048, scale: 2, stop: 1000)
path([.line([.infinity, .nan]), .close], tolerance: 0.02, limit: 2048, scale: 2, stop: 1000)
path([.move([0, 0]), .line([1e6, -1e6]), .move([0, 0]), .line([1e6.nextUp, 0])], tolerance: 0.02, limit: 2048, scale: 2, stop: 1000)
path([.move([0, 0]), .line([1e6, -1e6])], tolerance: 0.02, limit: 2048, scale: 2, stop: 1000)
path([.move([0, 0]), .quad([.nan, -1e6], [0, 0])], tolerance: 0.02, limit: 2048, scale: 2, stop: 1000)
path([.move([0, 0])] + (1...3000).map { .line([Double($0), Double($0 % 2)]) }, tolerance: 0.02, limit: 2048, scale: 2, stop: 1000)
crossings(Array(repeating: [Float(0), 0, 10, 10], count: 1500).flatMap { $0 }, stop: 1000)
crossings([0, 0, 10, 10, 10, 0, 0, 10, 12, 13], stop: 1)
for m in [Double.nan, -.infinity, -1e6, -0.0, 0, 2.5, 2.5.nextDown, 64, 79.397, 80, 95, 100, 114, 150, 160, 160.nextDown, 200, 4096.5.nextDown, 4096.5, 1e6, .infinity] {
    geometry([-0.0, 0.11, m, 30], m, m, 1)
    geometry([0.0, 0.0, 10.0, m], m, .nan, 1)
}
for side in [0, 1, 2, 3, 4, 512, 552, 4096, 4097] {
    for count in [0, 1, 200, 2048] { work(side, max(1, side / 2), count) }
}
half([0.0, -0.0, .nan, -.nan, .infinity, -.infinity, 65_504, Float(65_520).nextDown, 65_520, Float.leastNonzeroMagnitude, Float.leastNormalMagnitude, Float(bitPattern: 0x3300_0000), Float(bitPattern: 0x3300_0001)])
for start in stride(from: UInt32(0), to: UInt32(65536), by: 256) {
    half((start..<(start + 256)).map { Float(Float16(bitPattern: UInt16($0))) })
}

var seed: UInt64 = 0x9e3779b97f4a7c15
func random() -> UInt32 {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return UInt32(truncatingIfNeeded: seed >> 32)
}
func scaled(_ range: Double) -> Double {
    (Double(random()) / 4294967296 * 2 - 1) * range
}
func point() -> [Double] { [scaled(600), scaled(600)] }
for index in 0..<600 {
    geometry([scaled(1e6), scaled(1e6), abs(scaled(200)), abs(scaled(200))],
             scaled(220), scaled(80), abs(scaled(4)))
    var steps: [SDF.Step] = [.move(point())]
    for _ in 0..<(index % 13 + 1) {
        switch random() % 5 {
        case 0: steps.append(.line(point()))
        case 1: steps.append(.quad(point(), point()))
        case 2: steps.append(.cubic(point(), point(), point()))
        case 3: steps.append(.move(point()))
        default: steps.append(.close)
        }
    }
    path(steps, tolerance: [0.02, 0.1, 1.0][index % 3], limit: [31, 2048, 16384][index % 3],
         scale: [0.5, 1.0, 2.0, 4.0][index % 4], stop: [0, 10, 1000][index % 3])
    half((0..<64).map { _ in Float(bitPattern: random()) })
}
try inputs.write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
try results.write(toFile: CommandLine.arguments[2], atomically: true, encoding: .utf8)
