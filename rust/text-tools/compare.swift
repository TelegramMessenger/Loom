import Dispatch
import Foundation

enum LoomText {
    static func identical(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
    static func firstMatch(of part: String, in text: String) -> Range<String.Index>? { nil }
}

public enum Value {
    case string(String), bool(Bool), record([String: Value]), list([Value])
}

func nibble(_ byte: UInt8) -> UInt32 { UInt32(byte < 58 ? byte - 48 : byte - 87) }

func units(_ hex: Substring) -> [UInt16] {
    let digits = Array(hex.utf8)
    return stride(from: 0, to: digits.count, by: 4).map { i in UInt16(digits[i..<i + 4].reduce(0) { $0 << 4 | nibble($1) }) }
}

func string(_ hex: Substring) -> String {
    let digits = Array(hex.utf8)
    return String(decoding: stride(from: 0, to: digits.count, by: 2).map { i in UInt8(digits[i..<i + 2].reduce(0) { $0 << 4 | nibble($1) }) }, as: UTF8.self)
}

func hex(_ text: String) -> String { text.utf8.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined() }
func show(_ range: Range<Int>) -> String { "\(range.lowerBound)-\(range.upperBound)" }
func show(_ range: NSRange) -> String { show(range.location..<range.location + range.length) }
func show(_ pairs: [Int: Int]) -> String { pairs.sorted { $0.key < $1.key }.map { "\($0)-\($1)" }.joined(separator: ",") }

let newest = 16
let rounds = CommandLine.arguments.dropFirst().first.flatMap { Int($0) }
let batch = CommandLine.arguments.dropFirst(2).first.flatMap { Int($0) } ?? 1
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
        for _ in 0..<batch { keep(work()) }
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
    case "markdown":
        let text = string(f[2]), bold = f[1] == "1"
        run({ (LoomMarkdown.needsParsing(text, bold: bold), LoomMarkdown.parse(text, bold: bold)) }) { needs, found in
            "\(needs) \(hex(found.string)) \(found.bold.map(show).joined(separator: ",")) \(found.links.map { show($0.range) + "=" + hex($0.target) }.joined(separator: ","))"
        }
    case "runs":
        let text = string(f[2]), keeps = f[1] == "1"
        run({
            var runs: [(String, String?)] = []
            LoomMarkdown.forEachLinkRun(text, keepUnmatchedBrackets: keeps) { runs.append(($0, $1)) }
            return runs
        }) { $0.map { hex($0) + "=" + ($1.map(hex) ?? "-") }.joined(separator: ",") }
    case "template":
        let source = string(f[2])
        run({
            let template = LoomMarkdownTemplate(), markers = f[1].split(separator: ",", omittingEmptySubsequences: false).map { template.insert(string($0)) }
            let text = String(String.UnicodeScalarView(source.unicodeScalars.flatMap { scalar in
                let index = Int(scalar.value) - 0xE000
                return Array((markers.indices.contains(index) ? markers[index] : String(Character(scalar))).unicodeScalars)
            }))
            return (markers[0].dropLast(5), template.substituted(text), template.plainRuns(text, emphasizeLinks: f[3] == "1"))
        }) { prefix, text, runs in
            var shown = [hex(text)]
            if case let .list(runs) = runs {
                for case let .record(run) in runs {
                    if case let .string(text)? = run["text"], case let .bool(bold)? = run["bold"] { shown.append(hex(text) + (bold ? "b" : "p")) }
                }
            }
            return shown.joined(separator: ",").replacingOccurrences(of: hex(String(prefix)), with: "@", options: .literal)
        }
    case "needs":
        let texts = f[1].split(separator: ",").map(string)
        run({ texts.map { LoomMarkdown.needsParsing($0) } }) { $0.map { $0 ? "1" : "0" }.joined() }
    case "spans":
        let text = units(f[2])
        let code = f[1].split(separator: ",").map { span in
            let edges = span.split(separator: "-").map { Int($0)! }
            return LoomMarkdownCode(open: edges[0], content: edges[0]..<edges[1], end: edges[1])
        }
        run({ LoomMarkdown.links(in: text, code: code) }) { $0.map { "\($0.open):\($0.close):\(show($0.target)):\($0.end)" }.joined(separator: ",") }
    case "clusters":
        let text = units(f[3]), source = NSString(characters: text, length: text.count)
        run({ TextMorphDiff.graphemes(source, in: NSRange(location: Int(f[1])!, length: Int(f[2])!)) }) { $0.map { "\($0.location)+\($0.text.utf16.count)" + ($0.kind == .word ? "w" : $0.kind == .space ? "s" : "m") }.joined(separator: ",") }
    case "window":
        let a = units(f[2]), b = units(f[3]), spaces = f[1] == "1"
        let old = NSString(characters: a, length: a.count), new = NSString(characters: b, length: b.count)
        run({ TextMorphDiff.window(old, new, expandToSpace: spaces) }) { show($0.a) + " " + show($0.b) }
    case "pairs":
        let a = units(f[1]), b = units(f[2])
        let old = NSString(characters: a, length: a.count), new = NSString(characters: b, length: b.count)
        run({ TextMorphDiff.pairs(old, new) }, show)
    case "part":
        let a = units(f[1]), b = units(f[2]), edges = f[3].split(separator: ",").map { Int($0)! }
        let old = NSString(characters: a, length: a.count), new = NSString(characters: b, length: b.count)
        run({
            var pairs: [Int: Int] = [:]
            TextMorphDiff.pairs(in: old, new, rangeA: NSRange(edges[0]..<edges[1]), rangeB: NSRange(edges[2]..<edges[3]), into: &pairs)
            return pairs
        }, show)
    case "space":
        let text = units(f[1]), source = NSString(characters: text, length: text.count)
        run({ text.indices.map { TextMorphDiff.isSpaceUnit(source, at: $0) } }) { $0.map { $0 ? "1" : "0" }.joined() }
    case "kind":
        let letter = Unicode.Scalar(UInt32(f[1], radix: 16)!)!, properties = letter.properties
        let isWord = ["Letter", "Mark", "Number"].contains { "\(properties.generalCategory)".hasSuffix($0) }
        run({
            (properties.age?.major ?? .max) > newest || properties.generalCategory == .privateUse || isWord != CharacterSet.alphanumerics.contains(letter)
        }) { $0 ? "new" : "known" }
    default: fatalError("mode")
    }
    if output.utf8.count > 1 << 16 {
        print(output, terminator: "")
        output = ""
    }
}
print(output, terminator: "")
