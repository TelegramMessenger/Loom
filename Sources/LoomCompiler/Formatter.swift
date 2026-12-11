import Foundation

public enum LoomFormatter {
    public static func format(_ source: String, indent: String = "    ") -> String {
        let ns = source as NSString
        let all = LoomSyntax.tokens(source)
        let verbatim = all.compactMap { token -> NSRange? in
            token.kind == .string || token.kind == .interpolation ? token.range : nil
        }
        var verbatimIndex = 0
        var tokenIndex = 0
        var depth = 0

        var out: [(text: String, ending: String)] = []
        var location = 0
        let lines = source.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blank = 0
        for (index, line) in lines.enumerated() {
            let hasEnding = index < lines.count - 1
            let hasCRLF = hasEnding && line.hasSuffix("\r")
            let ending = hasEnding ? (hasCRLF ? "\r\n" : "\n") : ""
            let raw = hasCRLF ? String(line.dropLast()) : line
            let length = raw.utf16.count
            let nextLocation = location + length + ending.utf16.count
            while verbatimIndex < verbatim.count, NSMaxRange(verbatim[verbatimIndex]) <= location {
                verbatimIndex += 1
            }
            if verbatimIndex < verbatim.count, location > verbatim[verbatimIndex].location {
                blank = 0
                out.append((raw, ending))
                location = nextLocation
                continue
            }
            let lineEnd = location + length
            while verbatimIndex < verbatim.count, NSMaxRange(verbatim[verbatimIndex]) <= lineEnd {
                verbatimIndex += 1
            }
            let opensMultilineString = verbatimIndex < verbatim.count && verbatim[verbatimIndex].location < lineEnd
            let trimmed = opensMultilineString ? String(raw.drop(while: \.isWhitespace)) : raw.trimmingCharacters(in: .whitespaces)
            let leading = length - raw.drop { $0 == " " || $0 == "\t" }.utf16.count
            let firstChar = min(ns.length, location + leading)
            while tokenIndex < all.count, all[tokenIndex].range.location < firstChar {
                let token = all[tokenIndex]
                tokenIndex += 1
                guard token.kind == .symbol else { continue }
                switch ns.substring(with: token.range) {
                case "{", "(", "[": depth += 1
                case "}", ")", "]": depth = max(0, depth - 1)
                default: break
                }
            }
            var level = depth
            if let c = trimmed.first, c == "}" || c == ")" || c == "]" { level = max(0, level - 1) }
            if trimmed.hasPrefix(".") { level += 1 }
            if trimmed.isEmpty {
                blank += 1
                if blank <= 1 { out.append(("", ending)) }
            } else {
                blank = 0
                out.append((String(repeating: indent, count: level) + trimmed, ending))
            }
            location = nextLocation
        }
        while out.last?.text == "" && out.count > 1 { out.removeLast() }
        guard let last = out.last else { return "" }
        let finalEnding = source.utf8.last == 10 ? last.ending : ""
        return out.dropLast().map { $0.text + $0.ending }.joined() + last.text + finalEnding
    }
}
