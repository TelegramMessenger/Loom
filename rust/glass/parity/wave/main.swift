import Foundation
import LoomCore

var bytes = Data()
func emit(_ value: Double) {
    for shift in stride(from: 0, to: 64, by: 8) {
        bytes.append(UInt8(truncatingIfNeeded: value.bitPattern >> shift))
    }
}
func emit(_ values: [Float]) {
    for value in values {
        for shift in stride(from: 0, to: 32, by: 8) {
            bytes.append(UInt8(truncatingIfNeeded: value.bitPattern >> shift))
        }
    }
}
func sample(_ model: LoomGlassWaveModel, _ spec: LoomGlassWaveSpec, _ width: Double) {
    emit(Double(model.level))
    emit(Double(model.target))
    emit(Double(spec.edgeInset(width: width)))
    emit(model.parameters(width: width, spec: spec))
}

var ordinary = LoomGlassWaveModel(seed: 42)
for frame in 0..<900 {
    if frame % 37 == 0 { ordinary.setLevel(Double(frame % 111) / 111) }
    ordinary.advance(by: frame % 5 == 0 ? 0.05 : 1.0 / 120)
    sample(ordinary, LoomGlassWaveSpec(), 300)
}
for seed: Int in [0, 1, -1, .min, .max] {
    var random = LoomGlassWaveRandom(seed: seed)
    for _ in 0..<1000 { emit(random.next()) }
}
for level: Double in [-Double.infinity, -1, -0.0, 0, 0.5, 1, 2, .infinity, .nan] {
    for crests in 0...4 {
        for flat in [false, true] {
            var model = LoomGlassWaveModel(crests: crests, seed: -7)
            let spec = LoomGlassWaveSpec(["rest": .double(-1), "crests": .double(2.9),
                "amplitude": .double(0), "travel": .double(-0.0), "max": .double(.infinity),
                "disc": .double(2048), "flat": .bool(flat), "animated": .null, "seed": .int(-7)])
            emit(Double(spec.rest))
            emit(Double(spec.amplitude))
            emit(Double(spec.travel))
            emit(Double(spec.maxLevel))
            emit(Double(spec.crests))
            emit(Double(spec.overflow))
            emit(Double(spec.height))
            model.setLevel(level)
            for width: Double in [-1, -0.0, 0, 1, 50, 1024, .infinity] {
                model.advance(by: 0.05)
                sample(model, spec, width)
            }
        }
    }
}

var generator: UInt64 = 173
func next() -> UInt64 {
    generator = generator &* 6364136223846793005 &+ 1442695040888963407
    return generator >> 32
}
for scene in 0..<96 {
    let seed = Int(next()) - Int(UInt32.max) / 2
    let crests = 1 + Int(next() % 3)
    var spec = LoomGlassWaveSpec()
    spec.rest = Double(next() % 4097) / 4
    spec.amplitude = Double(1 + next() % 4096) / 4
    spec.travel = Double(next() % 4097) / 4
    spec.crests = crests
    spec.flat = scene % 11 == 0
    if scene % 3 == 0 { spec.disc = Double(1 + next() % 1024) }
    emit(Double(spec.overflow))
    emit(Double(spec.height))
    var model = LoomGlassWaveModel(crests: crests, seed: seed)
    for frame in 0..<80 {
        model.setLevel(Double(next() % 1100) / 1024)
        let dt = Double(next() % 384) / 1024
        model.advance(by: frame % 23 == 0 ? -dt : dt)
        let width = Double(next() % 4097) / 4
        sample(model, spec, width)
        emit(Double(LoomGlassWaveModel.ease(Double(next() % 1025) / 1024)))
    }
}
let widths = [Double.leastNonzeroMagnitude, 0.125, 1.0.nextDown, 1.0.nextUp, 70.0.nextDown, 70.0.nextUp, Double(Float.greatestFiniteMagnitude)]
let phases = [0.0, 1.0 / 60, 0.25, 1, 3, 20, 120, 120]
for crests in 1...3 {
    for (i, peak) in [0.0, 0.5, 1.0.nextDown, 1.0].enumerated() {
        var spec = LoomGlassWaveSpec()
        spec.crests = crests
        spec.rest = i % 2 == 0 ? 0.5 : 35
        spec.amplitude = 0.01
        spec.travel = 1024
        spec.disc = i % 2 == 0 ? 0.125 : nil
        var model = LoomGlassWaveModel(crests: crests, seed: -41)
        model.setLevel(peak)
        model.advance(by: 0.75)
        model.setLevel(-0.0)
        for dt in phases {
            model.advance(by: dt)
            for width in widths {
                sample(model, spec, width)
            }
        }
    }
}
FileHandle.standardOutput.write(bytes)
