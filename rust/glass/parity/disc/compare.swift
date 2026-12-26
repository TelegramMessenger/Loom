import Foundation
@testable import LoomCore

struct Fields {
    var tokens: IndexingIterator<[Substring]>

    mutating func word() -> Substring { tokens.next()! }
    mutating func int() -> Int { Int(word())! }
    mutating func double() -> Double { Double(bitPattern: UInt64(word(), radix: 16)!) }

    mutating func list(_ count: Int) -> Value {
        .list((0..<count).map { _ in .double(double()) })
    }

    mutating func records(_ width: Int) -> Value {
        let count = int()
        return .list((0..<count).map { _ in list(width) })
    }
}

func bits(_ value: Double) -> String {
    let hex = String(value.bitPattern, radix: 16)
    return String(repeating: "0", count: 16 - hex.count) + hex
}

while let line = readLine() {
    var f = Fields(tokens: line.split(separator: " ").makeIterator())
    let kind = f.word()
    if kind == "R" {
        print("R " + bits(LoomDiscPlacement.noise(f.int())))
        continue
    }
    var record: [String: Value] = ["size": f.list(2)]
    if f.word() == "G" {
        record["step"] = .double(f.double())
        record["margin"] = .double(f.double())
    } else {
        record["points"] = f.records(2)
    }
    record["rects"] = f.records(4)
    record["discs"] = f.records(3)
    if kind == "N" {
        record["mode"] = .string("nearest")
        record["to"] = f.list(2)
        record["inset"] = .double(f.double())
        record["clearance"] = .double(f.double())
        if f.int() != 0 { record["reach"] = .double(f.double()) }
    } else {
        record["mode"] = .string("best")
        record["limit"] = .double(f.double())
        record["min"] = .double(f.double())
        record["room"] = f.list(3)
        record["ease"] = f.list(3)
    }
    let count = f.int()
    var terms: [Value] = []
    for _ in 0..<count {
        var term: [String: Value] = ["weight": .double(f.double()), "times": .double(f.double())]
        switch f.word() {
        case "S": term["term"] = .string("size")
        case "D": term["term"] = .string("distance"); term["to"] = f.list(2)
        case "R": term["term"] = .string("room"); term["cap"] = .double(f.double())
        case "G":
            term["term"] = .string("gap")
            term["spacing"] = .double(f.double())
            term["overlap"] = .double(f.double())
            term["cap"] = .double(f.double())
        case "B": term["term"] = .string("balance"); term["to"] = f.list(2)
        case "A": term["term"] = .string("align"); term["width"] = .double(f.double())
        case "N": term["term"] = .string("noise"); term["seed"] = .int(f.int())
        default: fatalError("Неизвестный критерий")
        }
        terms.append(.record(term))
    }
    record["terms"] = .list(terms)
    let result = LoomDiscPlacement.call(.record(record))
    if case let .list(values) = result {
        print(([String(kind)] + values.map { bits($0.asDouble!) }).joined(separator: " "))
    } else {
        precondition(result.isNull)
        print("-")
    }
}
