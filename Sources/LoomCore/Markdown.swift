import Foundation

public struct LoomMarkdown {
    public var string: String
    public var bold: [NSRange]
    public var links: [(range: NSRange, target: String)]

    public static let linksOnly = "links"

    public static func needsParsing(_ text: String, bold: Bool = true) -> Bool {
        text.contains("[") || (bold && text.contains("**"))
    }

    private static func parseBold(_ text: String, links: [(range: NSRange, target: String)] = []) -> LoomMarkdown {
        let source = text as NSString
        var output = ""
        var bold: [NSRange] = []
        var cursor = 0
        var offset = 0
        var inside = false
        var markers: [NSRange] = []
        while cursor < source.length {
            let marker = source.range(of: "**", range: NSRange(location: cursor, length: source.length - cursor))
            guard marker.location != NSNotFound else { break }
            let length = marker.location - cursor
            if length > 0 {
                output.append(source.substring(with: NSRange(location: cursor, length: length)))
                if inside {
                    if let last = bold.last, last.upperBound == offset {
                        bold[bold.count - 1].length += length
                    } else {
                        bold.append(NSRange(location: offset, length: length))
                    }
                }
                offset += length
            }
            if !links.isEmpty { markers.append(marker) }
            cursor = marker.upperBound
            inside.toggle()
        }
        if cursor < source.length { output.append(source.substring(from: cursor)) }
        var index = 0
        var removed = 0
        func position(_ boundary: Int) -> Int {
            while index < markers.count, markers[index].upperBound <= boundary {
                removed += markers[index].length
                index += 1
            }
            let partial = index < markers.count ? max(0, boundary - markers[index].location) : 0
            return boundary - removed - partial
        }
        var adjusted: [(range: NSRange, target: String)] = []
        for link in links {
            let start = position(link.range.location)
            let end = position(link.range.upperBound)
            appendLink(link.target, range: NSRange(location: start, length: end - start), to: &adjusted)
        }
        return LoomMarkdown(string: output, bold: bold, links: adjusted)
    }

    public static func parse(_ text: String, bold detectBold: Bool = true) -> LoomMarkdown {
        guard needsParsing(text, bold: detectBold) else { return LoomMarkdown(string: text, bold: [], links: []) }
        if !text.utf8.contains(UInt8(ascii: "[")) { return parseBold(text) }
        var out = ""
        var links: [(range: NSRange, target: String)] = []
        var offset = 0
        forEachLinkRun(text) { label, target in
            let length = label.utf16.count
            if let target { appendLink(target, range: NSRange(location: offset, length: length), to: &links) }
            out.append(label)
            offset += length
        }
        return detectBold ? parseBold(out, links: links) : LoomMarkdown(string: out, bold: [], links: links)
    }

    public static func forEachLinkRun(_ text: String, keepUnmatchedBrackets: Bool = true, _ append: (String, String?) -> Void) {
        let marker = keepUnmatchedBrackets ? "](" : "["
        if (text as NSString).range(of: marker, options: .literal).location == NSNotFound {
            if !text.isEmpty { append(text, nil) }
            return
        }
        let bytes = Array(text.utf8)
        func piece(_ range: Range<Int>) -> String {
            String(decoding: bytes[range], as: UTF8.self)
        }
        var start = 0
        var square = Delimiter()
        var round = Delimiter()
        for i in bytes.indices where i >= start && bytes[i] == UInt8(ascii: "[") {
            guard let close = square.find(UInt8(ascii: "]"), in: bytes, from: i + 1),
                  close + 1 < bytes.count, bytes[close + 1] == UInt8(ascii: "("),
                  let end = round.find(UInt8(ascii: ")"), in: bytes, from: close + 2) else {
                if !keepUnmatchedBrackets {
                    if i > start { append(piece(start..<i), nil) }
                    start = i + 1
                }
                continue
            }
            if i > start { append(piece(start..<i), nil) }
            let label = unescape(piece(i + 1 ..< close))
            let target = unescape(piece(close + 2 ..< end))
            append(label, target)
            start = end + 1
        }
        if start == 0 { append(text, nil) }
        else if start < bytes.count { append(piece(start..<bytes.count), nil) }
    }

    private static func appendLink(_ target: String, range: NSRange, to links: inout [(range: NSRange, target: String)]) {
        guard range.length > 0 else { return }
        if let last = links.last, last.range.upperBound == range.location, last.target == target {
            links[links.count - 1].range.length += range.length
        } else {
            links.append((range, target))
        }
    }

    private struct Delimiter {
        var index = 0

        mutating func find(_ byte: UInt8, in bytes: [UInt8], from start: Int) -> Int? {
            index = max(index, start)
            while index < bytes.count {
                if bytes[index] == byte && bytes[index - 1] != UInt8(ascii: "\\") { return index }
                index += 1
            }
            return nil
        }
    }

    private static func unescape(_ x: String) -> String {
        var result = ""
        var escape = false
        for character in x {
            if escape { result.append(character); escape = false }
            else if character == "\\" { escape = true }
            else { result.append(character) }
        }
        return result
    }
}
