import Foundation
import LoomCompiler
@testable import LoomCore

func stored(_ value: Value) -> Data {
    var body = Writer(), out = Writer()
    body.value(value)
    out.uint(body.stringList.count)
    for s in body.stringList {
        out.uint(s.utf8.count)
        out.bytes += s.utf8
    }
    out.uint(body.shapeKeyIndices.count)
    for keys in body.shapeKeyIndices {
        out.uint(keys.count)
        for i in keys { out.uint(i) }
    }
    return Data(out.bytes + body.bytes)
}

func read(_ data: Data, limits: DecodeLimits = DecodeLimits()) throws -> LoomShaderProgram {
    var r = Reader(Array(data), limits: limits)
    guard data.count <= r.limits.maxBytes else { throw r.fail("too large") }
    let strings = try r.uint(max: r.limits.maxStrings)
    for _ in 0..<strings {
        let n = try r.uint(max: min(r.bytes.count, LoomRuntimeLimits.stringBytes))
        guard n <= r.bytes.count - r.pos else { throw r.fail("string past end") }
        guard let text = String(bytes: r.bytes[r.pos..<r.pos+n], encoding: .utf8) else { throw r.fail("bad utf8") }
        r.strings.append(text)
        r.pos += n
    }
    try r.shapeTable()
    let value = try r.value()
    guard r.pos == r.bytes.count else { throw r.fail("trailing bytes") }
    return try LoomShaderProgram(value: value)
}

func capture(_ source: String, name: String) throws -> LoomShaderProgram {
    let p = try LoomShaderLanguage.compile(source, name: name)
    print("test", stored(p.value).base64EncodedString())
    return p
}

func captureEdge(_ p: LoomShaderProgram) {
    if CommandLine.arguments[1] == "edge" {
        print(Data(p.metalSource(name: "edge").utf8).base64EncodedString())
        print(Data(p.wgslSource().utf8).base64EncodedString())
    } else {
        print("edge", stored(p.value).base64EncodedString())
    }
}

func main() throws {
    switch CommandLine.arguments[1] {
    case "memory":
        for seed in 1...3200 {
            var maker = Maker(UInt64(seed))
            let p = maker.program()
            if (try? LoomShaderProgram(value: p.value)) != nil { continue }
            try p.validate()
            print(stored(p.value).base64EncodedString(), Data(p.metalSource(name: "s").utf8).base64EncodedString(),
                  Data(p.wgslSource().utf8).base64EncodedString(), try cpu(p, rounds: 12))
        }
    case "limits":
        try Limits.programs()
    case "edge":
        try ShaderLanguageTests().testSharedEmitterCoversAllTargetEdgeCases()
    case "benchmarks":
        for (name, source) in try ShaderLanguageTests.builtInCorpus() where ["loom_gradient", "loom_aurora", "loom_meshGradient"].contains(name) {
            print(name, stored(try LoomShaderLanguage.compile(source, name: name).value).base64EncodedString())
        }
    case "corpus":
        try fixtures()
        for number: Value in [.bool(true), .string("-0.0"), .string("0x1.bcp+2"), .string("1e-46"), .string("1e39"), .string("0x1p3"), .string("1." + String(repeating: "0", count: 16_382)),
                              .double(.infinity), .double(-.infinity), .double(.nan), .double(Double(Float.greatestFiniteMagnitude))] {
            let expression = Value.list([.int(13), .int(48), .list([.int(0), number])])
            let function = Value.record(["p": .bool(false), "l": .list([]), "r": .double(48.1),
                                         "b": .list([.list([.int(3), expression])])])
            let value = Value.record(["v": .string("1"), "kind": .string("fill"), "g": .list([]), "gv": .list([]), "f": .list([function])])
            print("numbers", stored(value).base64EncodedString())
        }
        for seed in 1...3200 {
            var maker = Maker(UInt64(seed))
            let p = maker.program()
            try p.validate()
            print("random", stored(p.value).base64EncodedString())
        }
    case "sources":
        while let line = readLine() {
            let parts = line.split(separator: " ")
            let source = String(decoding: Data(base64Encoded: String(parts[1]))!, as: UTF8.self)
            do {
                let p = try LoomShaderLanguage.compile(source, name: String(parts[0]))
                print(stored(p.value).base64EncodedString())
            } catch { print("!") }
        }
    case "placed":
        var programs: [LoomShaderProgram] = []
        while let line = readLine() { programs.append(try read(Data(base64Encoded: line)!)) }
        try placed(programs)
    case "bench":
        let a = CommandLine.arguments
        try bench(Data(contentsOf: URL(fileURLWithPath: a[2])), Int(a[3])!, Int(a[4])!, Int(a[5])!, Int(a[6])!)
    default:
        let limits = CommandLine.arguments.contains("--bundled") ? DecodeLimits.bundled : DecodeLimits()
        while let line = readLine() {
            do {
                let p = try read(Data(base64Encoded: line)!, limits: limits)
                if CommandLine.arguments[1] == "gpu" {
                    print(Data(p.metalSource(name: "s").utf8).base64EncodedString(), Data(p.wgslSource().utf8).base64EncodedString())
                } else if CommandLine.arguments[1] == "cpu" {
                    print(try cpu(p, rounds: Int(CommandLine.arguments[2])!))
                } else {
                    print(p.work.bitPattern, stored(p.value).base64EncodedString())
                }
            } catch { print("!\(error)") }
        }
    }
}
try main()

func cpu(_ p: LoomShaderProgram, rounds: Int) throws -> String {
    let machine = try LoomShaderMachine(p)
    var result = [String(machine.cost.bitPattern)]
    var state: UInt32 = 0x79120ac
    let edge: [Float] = [.nan, .infinity, -.infinity, 0, -0.0, 0.5, -0.5, 1.5, -2.5,
                         3e9, -3e9, Float(bitPattern: 71362), 4294967296, 7, -7, 33,
                         .leastNonzeroMagnitude, -.leastNonzeroMagnitude, .greatestFiniteMagnitude,
                         -.greatestFiniteMagnitude, -1, 1, .leastNormalMagnitude, Float(bitPattern: 0xffc00012)]
    func number() -> Float {
        state = state &* 1664525 &+ 1013904223
        return Float(Int32(bitPattern: state) >> 8) / 1048576
    }
    var samples = 0
    machine.sampler = { tex, uv, lod in
        samples += 1
        return SIMD4(uv.x, uv.y * 0.5, lod ?? 0.25, Float(tex.rawValue + 1))
    }
    for j in 0..<rounds {
        for input in LoomShaderInput.allCases {
            machine.set(input, (0..<input.type.components).map { _ in number() })
        }
        for i in 0..<8 { machine.setArgument(i, SIMD4(number(), number(), number(), number())) }
        if p.kind == .place {
            result += machine.place().map { String($0.bitPattern) }
            continue
        }
        var x = SIMD4<Float>(), y = SIMD4<Float>()
        for i in 0..<4 {
            if j < 4 { x[i] = number(); y[i] = number() }
            else { x[i] = edge[((j-4)*4+i) % edge.count]; y[i] = edge[((j-4)*4+i) / edge.count % edge.count] }
        }
        machine.set(.position, lanes: x, y)
        machine.set(.color, lanes: y, x, -y, x)
        let mask = j == 1 ? 5 : j == 2 ? 10 : 15
        let v = machine.run(SIMD4<Int32>(1,2,4,8) & Int32(mask) .!= 0)
        for i in 0..<4 where mask & (1<<i) != 0 {
            for value in [v.x[i], v.y[i], v.z[i], v.w[i]] { result.append(String(value.bitPattern)) }
        }
    }
    result.append(String(samples))
    return result.joined(separator: " ")
}

func cpuTime() -> UInt64? {
    guard let text = try? String(contentsOfFile: "/proc/thread-self/schedstat", encoding: .utf8),
          let value = text.split(separator: " ").first else { return nil }
    return UInt64(value)
}

func bench(_ data: Data, _ width: Int, _ height: Int, _ repeats: Int, _ batch: Int) throws {
    let p = try read(data)
    let machine = try LoomShaderMachine(p)
    machine.set(.size, SIMD4(Float(width), Float(height), 0, 0))
    machine.set(.targetSize, SIMD4(Float(width), Float(height), 0, 0))
    machine.set(.scale, SIMD4(1,0,0,0))
    for i in 0..<4 { machine.setArgument(i, SIMD4(0.15 * Float(i+1), 0.3, 0.7, 1)) }
    #if !SWITCH
    let points = SIMDMask<SIMD4<Int32>>(repeating: true)
    #endif
    var picture = [SIMD4<Float>](repeating: .zero, count: width * height)
    for group in 0...repeats {
        var checksum: UInt64 = 0
        let cpu = cpuTime()
        let begin = DispatchTime.now().uptimeNanoseconds
        for frame in (group * batch)..<((group + 1) * batch) {
            if width == 0 {
                for _ in 0..<height {
                    let item = try read(data)
                    checksum &+= UInt64(item.functions.count)
                }
            } else {
                machine.set(.time, SIMD4(Float(frame) * 0.125, 0, 0, 0))
                #if SWITCH
                precondition(machine.draw(width: width, height: height, budget: 600_000_000, into: &picture))
                #else
                for y in 0..<height {
                    for x in stride(from: 0, to: width, by: 4) {
                        machine.set(.position, lanes: SIMD4<Float>(0.5, 1.5, 2.5, 3.5) + Float(x), SIMD4(repeating: Float(y) + 0.5))
                        let v = machine.run(points)
                        for i in 0..<4 { picture[y * width + x + i] = SIMD4(v.x[i], v.y[i], v.z[i], v.w[i]) }
                    }
                }
                #endif
                for v in picture {
                    checksum &+= UInt64(v.x.bitPattern) &+ UInt64(v.y.bitPattern) &+ UInt64(v.z.bitPattern) &+ UInt64(v.w.bitPattern)
                }
            }
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds - begin
        let ns = cpu.flatMap { start in cpuTime().map { $0 - start } } ?? elapsed
        if group > 0 { print(elapsed, checksum, machine.bytes, ns, highWater()) }
    }
}

func placed(_ programs: [LoomShaderProgram]) throws {
    let w = 67, h = 35, size = SIMD2<Float>(67,35)
    let placer = try LoomShaderMachine(programs[0])
    let layer = LoomPlacedSpriteLayer(width: w, height: h)!
    var dense = Array(repeating: SIMD4<Float>.zero, count: w*h)
    var coverage = LoomPlacedSpriteCoverage(width: w, height: h, size: size)!
    let cases: [(Int, Int, [SIMD4<Float>])] = [
        (1, 1, [SIMD4(65,34,4,0), SIMD4(1,0,0,1), SIMD4(0,0,0,1)]),
        (2, 4, [SIMD4(31,31,26,0.7), SIMD4(0.75,0.25,2,0.6), SIMD4(4,-7,0.15,1)]),
        (1, 3, [SIMD4(66.2,34,17,0.3), SIMD4(3,0.75,-0.5,1.5), SIMD4(-2,-1,0.2,2)]),
        (2, 2, [SIMD4(-2,4,17,-0.4), SIMD4(0.25,0.125,0.75,-0.5), SIMD4(5,1,0.2,1)]),
        (1, 1, [SIMD4(33,17,100,0), SIMD4(0.125,-0.25,0.5,0.25), SIMD4(0,0,0,1)])
    ]
    func pixel(_ i: Int, _ v: SIMD4<Float>) {
        print(i, v.x.bitPattern, v.y.bitPattern, v.z.bitPattern, v.w.bitPattern)
    }
    for (which, count, args) in cases {
        let f = try LoomShaderMachine(programs[which])
        let ok = coverage.add(placer: placer, count: count, time: 0.25, arguments: args + Array(repeating: .zero, count: 5))
        LoomPlacedSprites.draw(fragment: f, placer: placer, count: count, size: size, width: w, height: h, time: 0.25, arguments: args, into: &dense)
        LoomPlacedSprites.draw(fragment: f, placer: placer, count: count, size: size, width: w, height: h, time: 0.25, arguments: args, into: layer)
        print(ok, layer.allocatedPixels)
        layer.forEachPixel(pixel)
        for (at, value) in dense.enumerated() { pixel(at, value) }
    }
}

func highWater() -> Int {
    guard let text = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8),
          let line = text.split(separator: "\n").first(where: { $0.hasPrefix("VmHWM:") })
    else { return 0 }
    return Int(line.split(whereSeparator: { $0.isWhitespace })[1]) ?? 0
}
