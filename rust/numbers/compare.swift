import Foundation
import LoomCore

@main struct Reference {
    static let functions: [Builtin] = [.abs, .round, .floor, .ceil, .sin, .cos, .tan, .atan2, .pow, .sqrt]

    static func read(_ bytes: ArraySlice<UInt8>) -> Value {
        let bits = bytes.dropFirst().reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        switch bytes.first! {
        case 0: return .null
        case 1: return .bool(bits != 0)
        case 2: return .int(Int(Int64(bitPattern: bits)))
        default: return .double(Double(bitPattern: bits))
        }
    }

    static func write(_ value: Value, _ output: inout [UInt8]) {
        let (kind, bits): (UInt8, UInt64) = switch value {
        case .null: (0, 0)
        case let .bool(b): (1, b ? 1 : 0)
        case let .int(i): (2, UInt64(bitPattern: Int64(i)))
        case let .double(d): (3, d.isNaN ? 0x7ff8_0000_0000_0000 : d.bitPattern)
        default: fatalError("not a number: \(value)")
        }
        output.append(kind)
        for shift in stride(from: UInt64(0), to: 64, by: 8) { output.append(UInt8(truncatingIfNeeded: bits >> shift)) }
    }

    static func main() throws {
        let programs = (UInt8(0)..<14).map { Expr(code: [.slot(0), .slot(1), .binary(BinaryOp(rawValue: $0)!)]) }
            + [Expr(code: [.slot(0), .unary(.neg)])]
            + functions.map { $0 == .atan2 || $0 == .pow ? Expr(code: [.slot(0), .slot(1), .call($0, 2)]) : Expr(code: [.slot(0), .call($0, 1)]) }
        let input = [UInt8](try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        var output: [UInt8] = []
        for start in stride(from: 0, to: input.count, by: 19) {
            let slots = [read(input[start + 1..<start + 10]), read(input[start + 10..<start + 19])]
            write(VM.eval(programs[Int(input[start])], slots: slots, locals: [], env: nil), &output)
        }
        try Data(output).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    }
}
