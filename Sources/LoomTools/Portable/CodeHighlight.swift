import Foundation
import LoomCompiler

public struct LoomCodeDiagnostic: Equatable {
    public let line: Int
    public let column: Int
    public let message: String
    public let isError: Bool

    public init(line: Int, column: Int, message: String, isError: Bool = true) {
        self.line = line
        self.column = column
        self.message = message
        self.isError = isError
    }
}

public struct LoomCodeToken: Equatable {
    public enum Kind: String {
        case keyword, view, string, number, comment, symbol, enumCase, binding, interpolation
        case library, member, state, key, literal
    }

    public let kind: Kind
    public let range: NSRange
}

extension LoomCodeToken {
    static func classify(_ text: String, syntax: CodeTyping.Syntax, libraries: Set<String>) -> [LoomCodeToken] {
        switch syntax {
        case .plain: return []
        case .json: return json(text)
        case .loom: return loom(text, libraries: libraries)
        }
    }

    private static func loom(_ text: String, libraries: Set<String>) -> [LoomCodeToken] {
        let ns = text as NSString
        var states = Set<String>()
        if let regex = try? NSRegularExpression(pattern: "\\bstate\\s+([A-Za-z_][A-Za-z0-9_]*)") {
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) where match.numberOfRanges > 1 {
                states.insert(ns.substring(with: match.range(at: 1)))
            }
        }
        var out: [LoomCodeToken] = []
        for token in LoomSyntax.tokens(text) {
            let kind: LoomCodeToken.Kind
            switch token.kind {
            case .keyword: kind = .keyword
            case .view: kind = .view
            case .string: kind = .string
            case .interpolation: kind = .interpolation
            case .number: kind = .number
            case .comment: kind = .comment
            case .symbol: kind = .symbol
            case .enumCase:
                let end = NSMaxRange(token.range)
                let next = end < ns.length ? ns.character(at: end) : 0
                let beforeDot = token.range.location > 1 ? ns.character(at: token.range.location - 2) : 0
                let chained = (beforeDot >= 48 && beforeDot <= 57) || (beforeDot >= 65 && beforeDot <= 90) || (beforeDot >= 97 && beforeDot <= 122) || beforeDot == 95 || beforeDot == 41 || beforeDot == 34
                kind = next == 40 || chained ? .member : .enumCase
            case .binding: kind = .binding
            case .identifier:
                let name = ns.substring(with: token.range)
                let end = NSMaxRange(token.range)
                let next = end < ns.length ? ns.character(at: end) : 0
                let previous = token.range.location > 0 ? ns.character(at: token.range.location - 1) : 0
                if next == 46, libraries.contains(name) { kind = .library }
                else if previous == 46 { kind = .member }
                else if states.contains(name) { kind = .state }
                else { continue }
            }
            out.append(LoomCodeToken(kind: kind, range: token.range))
        }
        return out
    }

    static func json(_ text: String) -> [LoomCodeToken] {
        let chars = Array(text.utf16)
        var out: [LoomCodeToken] = []
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == 34 {
                var j = i + 1
                while j < chars.count, chars[j] != 34, chars[j] != 10 {
                    j += chars[j] == 92 ? 2 : 1
                }
                let end = j < chars.count && chars[j] == 34 ? j + 1 : min(j, chars.count)
                var k = end
                while k < chars.count, chars[k] == 32 || chars[k] == 9 { k += 1 }
                let isKey = k < chars.count && chars[k] == 58
                out.append(LoomCodeToken(kind: isKey ? .key : .string, range: NSRange(location: i, length: end - i)))
                i = end
            } else if c == 45 || (48...57).contains(c) {
                var j = i + 1
                while j < chars.count, (48...57).contains(chars[j]) || chars[j] == 46 || chars[j] == 101 || chars[j] == 69 || chars[j] == 43 || chars[j] == 45 { j += 1 }
                out.append(LoomCodeToken(kind: .number, range: NSRange(location: i, length: j - i)))
                i = j
            } else if (97...122).contains(c) {
                var j = i
                while j < chars.count, (97...122).contains(chars[j]) { j += 1 }
                let word = String(decoding: chars[i..<j], as: UTF16.self)
                if ["true", "false", "null"].contains(word) { out.append(LoomCodeToken(kind: .literal, range: NSRange(location: i, length: j - i))) }
                i = j
            } else {
                i += 1
            }
        }
        return out
    }
}

struct CodeRepaint: Equatable {
    let range: NSRange
    let tokens: [LoomCodeToken]
}

struct CodeHighlight {
    private enum PendingJSONEdit {
        case none
        case single(range: NSRange, delta: Int)
        case multiple
    }

    private var pendingJSONEdit: PendingJSONEdit = .none
    private var jsonLinesAreIndependent = true
    private var pendingEdit: NSRange?
    private var highlightedTokens: [LoomCodeToken] = []
    private var highlightedLength = 0

    mutating func noteEdit(_ range: NSRange, changeInLength delta: Int, syntax: CodeTyping.Syntax) {
        pendingEdit = pendingEdit.map { NSUnionRange($0, range) } ?? range
        guard syntax == .json else { return }
        if case .none = pendingJSONEdit {
            pendingJSONEdit = .single(range: range, delta: delta)
        } else {
            pendingJSONEdit = .multiple
        }
    }

    mutating func discardEdits() {
        pendingJSONEdit = .none
        pendingEdit = nil
    }

    mutating func repaintAll(_ source: String, length: Int, syntax: CodeTyping.Syntax, libraries: Set<String>) -> CodeRepaint {
        discardEdits()
        if syntax == .json { jsonLinesAreIndependent = !source.contains("\\\n") }
        let all = LoomCodeToken.classify(source, syntax: syntax, libraries: libraries)
        highlightedTokens = syntax == .loom ? all : []
        highlightedLength = length
        return CodeRepaint(range: NSRange(location: 0, length: length), tokens: all)
    }

    mutating func repaintEdit(_ source: @autoclosure () -> String, length: Int, syntax: CodeTyping.Syntax, libraries: Set<String>) -> CodeRepaint? {
        guard syntax == .loom, let edited = pendingEdit, !highlightedTokens.isEmpty else { return nil }
        pendingEdit = nil
        let delta = length - highlightedLength
        guard NSMaxRange(edited) <= length else { return nil }
        let old = highlightedTokens
        let new = LoomCodeToken.classify(source(), syntax: syntax, libraries: libraries)
        var prefix = 0
        while prefix < old.count && prefix < new.count && old[prefix] == new[prefix] && NSMaxRange(new[prefix].range) <= edited.location { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix && suffix < new.count - prefix {
            let a = old[old.count - 1 - suffix], b = new[new.count - 1 - suffix]
            guard a.kind == b.kind, a.range.length == b.range.length, a.range.location + delta == b.range.location,
                  b.range.location >= NSMaxRange(edited) else { break }
            suffix += 1
        }
        var low = min(edited.location, prefix > 0 ? NSMaxRange(new[prefix - 1].range) : 0)
        var high = max(NSMaxRange(edited), new.count - suffix < new.count ? new[new.count - suffix].range.location : length)
        if prefix < new.count - suffix {
            low = min(low, new[prefix].range.location)
            high = max(high, NSMaxRange(new[new.count - suffix - 1].range))
        }
        high = min(high, length)
        highlightedTokens = new
        highlightedLength = length
        let dirty = NSRange(location: low, length: max(0, high - low))
        let local = new[prefix..<(new.count - suffix)].compactMap { token -> LoomCodeToken? in
            guard token.range.location >= low, NSMaxRange(token.range) <= high else { return nil }
            return LoomCodeToken(kind: token.kind, range: NSRange(location: token.range.location - low, length: token.range.length))
        }
        return CodeRepaint(range: dirty, tokens: local)
    }

    mutating func repaintJSONEdit(_ source: @autoclosure () -> String, length: Int, syntax: CodeTyping.Syntax, lines: inout LineOffsetIndex) -> CodeRepaint? {
        guard syntax == .json, jsonLinesAreIndependent, case let .single(edited, delta) = pendingJSONEdit else { return nil }
        let oldLength = lines.totalLength
        guard length == oldLength + delta, edited.location <= oldLength,
              edited.length >= delta, NSMaxRange(edited) <= length else { return nil }
        let oldRange = NSRange(location: edited.location, length: edited.length - delta)
        let line = lines.line(forOffset: edited.location)
        let start = lines.offset(forLine: line)
        let end = line < lines.lineCount ? lines.offset(forLine: line + 1) : oldLength
        guard NSMaxRange(oldRange) <= end, line == lines.lineCount || NSMaxRange(oldRange) < end else { return nil }
        let text = source() as NSString
        let replacement = text.substring(with: edited)
        let range = NSRange(location: start, length: end + delta - start)
        let changedLine = text.substring(with: range)
        guard !changedLine.contains("\\\n"),
              lines.applyEdit(range: oldRange, replacement: replacement, newLength: length) else { return nil }
        pendingJSONEdit = .none
        return CodeRepaint(range: range, tokens: LoomCodeToken.json(changedLine))
    }
}
