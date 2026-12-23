import Foundation

public enum LoomFormatter {
    public static func format(_ source: String, indent: String = "    ") -> String {
        format(source, indent: indent, trackingLine: 1).text
    }

    package static func format(_ source: String, indent: String = "    ", trackingLine: Int) -> (text: String, line: Int) {
        let tokens = LoomSyntax.lexed(source).tokens
        let verbatim = tokens.compactMap { token -> Range<Int>? in
            guard case .string = token.kind else { return nil }
            return token.loc.offset..<token.end
        }
        var verbatimIndex = 0
        var tokenIndex = 0
        var level = 0
        var openLevels: [Int] = []
        func passTokens(until end: Int) {
            while tokenIndex < tokens.count, tokens[tokenIndex].loc.offset < end {
                switch tokens[tokenIndex].kind {
                case .symbol("{"), .symbol("("), .symbol("["):
                    openLevels.append(level)
                case .symbol("}"), .symbol(")"), .symbol("]"):
                    level = min(level, openLevels.popLast() ?? 0)
                default:
                    break
                }
                tokenIndex += 1
            }
        }

        var out: [(text: String, ending: String)] = []
        var location = 0
        let lines = source.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blank = 0
        var outputLine = trackingLine
        for (index, line) in lines.enumerated() {
            if index + 1 == trackingLine { outputLine = out.count + 1 }
            let hasEnding = index < lines.count - 1
            let hasCRLF = hasEnding && line.hasSuffix("\r")
            let ending = hasEnding ? (hasCRLF ? "\r\n" : "\n") : ""
            let raw = hasCRLF ? String(line.dropLast()) : line
            let length = raw.utf16.count
            let lineEnd = location + length
            let nextLocation = lineEnd + ending.utf16.count
            while verbatimIndex < verbatim.count, verbatim[verbatimIndex].upperBound <= location {
                verbatimIndex += 1
            }
            if verbatimIndex < verbatim.count, location > verbatim[verbatimIndex].lowerBound {
                blank = 0
                out.append((raw, ending))
                passTokens(until: lineEnd)
                location = nextLocation
                continue
            }
            while verbatimIndex < verbatim.count, verbatim[verbatimIndex].upperBound <= lineEnd {
                verbatimIndex += 1
            }
            let opensMultilineString = verbatimIndex < verbatim.count && verbatim[verbatimIndex].lowerBound < lineEnd
            let trimmed = opensMultilineString ? String(raw.drop(while: \.isWhitespace)) : raw.trimmingCharacters(in: .whitespaces)
            level = openLevels.last.map { $0 + 1 } ?? 0
            if tokenIndex < tokens.count {
                switch tokens[tokenIndex].kind {
                case .symbol("}"), .symbol(")"), .symbol("]"):
                    if tokens[tokenIndex].loc.offset < lineEnd { level = openLevels.last ?? 0 }
                case .symbol("."), .symbol("?."):
                    if tokenIndex > 0, endsExpression(tokens[tokenIndex - 1]) { level += 1 }
                default:
                    break
                }
            }
            if trimmed.isEmpty {
                blank += 1
                if blank <= 1 { out.append(("", ending)) }
            } else {
                blank = 0
                out.append((String(repeating: indent, count: level) + trimmed, ending))
            }
            passTokens(until: lineEnd)
            location = nextLocation
        }
        while out.last?.text == "" && out.count > 1 { out.removeLast() }
        guard let last = out.last else { return ("", 1) }
        let finalEnding = source.utf8.last == 10 ? last.ending : ""
        let text = out.dropLast().map { $0.text + $0.ending }.joined() + last.text + finalEnding
        return (text, outputLine)
    }

    private static func endsExpression(_ token: Token) -> Bool {
        switch token.kind {
        case .ident, .number, .string, .symbol(")"), .symbol("]"), .symbol("}"): return true
        default: return false
        }
    }
}
