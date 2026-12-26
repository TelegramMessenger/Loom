import Dispatch
import Foundation

func nibble(_ byte: UInt8) -> UInt32 { UInt32(byte < 58 ? byte - 48 : byte - 87) }

func units(_ hex: Substring) -> [UInt16] {
    let digits = Array(hex.utf8)
    return stride(from: 0, to: digits.count, by: 4).map { i in UInt16(digits[i..<i + 4].reduce(0) { $0 << 4 | nibble($1) }) }
}

func show(_ range: Range<Int>) -> String { "\(range.lowerBound)-\(range.upperBound)" }
func show(_ range: NSRange) -> String { show(range.location..<range.location + range.length) }

let newest = 16
let rounds = CommandLine.arguments.dropFirst().first.flatMap { Int($0) }
var output = ""

@inline(never)
func keep<T>(_ value: T) { withExtendedLifetime(value) {} }

func run<T>(_ work: () -> T, _ show: (T) -> String) {
    guard let rounds else {
        output += show(work()) + "\n"
        return
    }
    var times: [UInt64] = []
    for _ in 0..<rounds {
        let start = DispatchTime.now().uptimeNanoseconds
        keep(work())
        times.append(DispatchTime.now().uptimeNanoseconds - start)
    }
    times.sort()
    output += times.isEmpty ? "\n" : "\(times[times.count / 2]) \(times[times.count - 1])\n"
}

while let input = readLine() {
    let f = input.split(separator: " ", omittingEmptySubsequences: false)
    switch f[0] {
    case "links":
        let text = units(f[1])
        run({ LoomLinkScanner.ranges(in: text) }) { $0.map(show).joined(separator: " ") }
    case "tail":
        let text = units(f[3]), range = Int(f[1])!..<Int(f[2])!
        run({ LoomLinkScanner.hasCompleteLinkTail(text, in: range) }) { "\($0)" }
    case "age":
        let properties = Unicode.Scalar(UInt32(f[1], radix: 16)!)!.properties
        let age = properties.age.map { $0.major } ?? .max
        run({ age > newest || properties.generalCategory == .privateUse }) { $0 ? "new" : "known" }
    default: fatalError("mode")
    }
    if output.utf8.count > 1 << 16 {
        print(output, terminator: "")
        output = ""
    }
}
print(output, terminator: "")
