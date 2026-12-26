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

func read(_ data: Data) throws -> LoomShaderProgram {
    var r = Reader(Array(data), limits: DecodeLimits())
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

func main() throws {
    switch CommandLine.arguments[1] {
    case "corpus":
        try fixtures()
        for number: Value in [.bool(true), .string("-0.0"), .string("0x1.bcp+2"), .string("1e-46"), .string("1e39"),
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
    default:
        while let line = readLine() {
            do {
                let p = try read(Data(base64Encoded: line)!)
                print(p.work.bitPattern, stored(p.value).base64EncodedString())
            } catch { print("!\(error)") }
        }
    }
}
try main()
