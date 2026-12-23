enum LoomCodeInlineColor: Equatable {
    case token(String)
    case hex(String)
}

enum LoomCodeLineScanner {
    private static let colorModifiers: [[UInt8]] = [
        Array("color".utf8),
        Array("background".utf8),
        Array("fill".utf8),
        Array("tint".utf8),
        Array("border".utf8),
    ]
    private static let colorKeyword: [UInt8] = Array("color".utf8)
    private static let imageCallNames: [[UInt8]] = [
        Array("Image".utf8),
        Array("RowIcon".utf8),
    ]
    private static let nameKeyword: [UInt8] = Array("name".utf8)

    static func colorTokens(in line: String, limit: Int = 3) -> [LoomCodeInlineColor] {
        guard limit > 0, !line.isEmpty else { return [] }
        let utf8 = line.utf8
        let end = utf8.endIndex
        var result: [LoomCodeInlineColor] = []
        var cur = utf8.startIndex
        while cur < end && result.count < limit {
            switch utf8[cur] {
            case 46:
                if let (name, next) = scanModifierColor(in: line, utf8: utf8, from: cur) {
                    result.append(.token(name))
                    cur = next
                    continue
                }
            case 99:
                if let (name, next) = scanNamedColor(in: line, utf8: utf8, from: cur) {
                    result.append(.token(name))
                    cur = next
                    continue
                }
            case 34:
                if let (hex, next) = scanHexLiteral(in: utf8, from: cur) {
                    result.append(.hex(hex))
                    cur = next
                    continue
                }
            default:
                break
            }
            utf8.formIndex(after: &cur)
        }
        return result
    }

    static func imageCalls(in line: String, limit: Int = 2) -> [String] {
        guard limit > 0, !line.isEmpty else { return [] }
        let utf8 = line.utf8
        let end = utf8.endIndex
        var result: [String] = []
        var cur = utf8.startIndex
        while cur < end && result.count < limit {
            let byte = utf8[cur]
            if (byte == 73 || byte == 82), let (name, next) = scanImageCall(in: line, utf8: utf8, from: cur) {
                result.append(name)
                cur = next
                continue
            }
            utf8.formIndex(after: &cur)
        }
        return result
    }

    private static func matchBytes(_ target: [UInt8], in utf8: String.UTF8View, at start: String.UTF8View.Index) -> String.UTF8View.Index? {
        var cur = start
        let end = utf8.endIndex
        for expected in target {
            guard cur < end, utf8[cur] == expected else { return nil }
            utf8.formIndex(after: &cur)
        }
        return cur
    }

    private static func skipWhitespace(in text: String, utf8: String.UTF8View, from start: String.UTF8View.Index) -> String.UTF8View.Index {
        var cur = start
        let end = utf8.endIndex
        while cur < end {
            let byte = utf8[cur]
            if byte == 32 || (byte >= 9 && byte <= 13) {
                utf8.formIndex(after: &cur)
                continue
            }
            if byte >= 128, let scalarIdx = cur.samePosition(in: text.unicodeScalars),
               text.unicodeScalars[scalarIdx].properties.isWhitespace {
                let nextScalar = text.unicodeScalars.index(after: scalarIdx)
                cur = nextScalar.samePosition(in: utf8) ?? end
                continue
            }
            break
        }
        return cur
    }

    private static func isIdentifierStart(_ byte: UInt8) -> Bool {
        (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
    }

    private static func isIdentifierContinue(_ byte: UInt8) -> Bool {
        isIdentifierStart(byte) || (byte >= 48 && byte <= 57) || byte == 95
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 70) || (byte >= 97 && byte <= 102)
    }

    private static func scanIdentifier(in utf8: String.UTF8View, from start: String.UTF8View.Index) -> (String, String.UTF8View.Index)? {
        let end = utf8.endIndex
        guard start < end, isIdentifierStart(utf8[start]) else { return nil }
        var cur = utf8.index(after: start)
        while cur < end, isIdentifierContinue(utf8[cur]) {
            utf8.formIndex(after: &cur)
        }
        return (String(decoding: utf8[start..<cur], as: UTF8.self), cur)
    }

    private static func scanModifierColor(in text: String, utf8: String.UTF8View, from dotIdx: String.UTF8View.Index) -> (String, String.UTF8View.Index)? {
        let end = utf8.endIndex
        let afterDot = utf8.index(after: dotIdx)
        var afterName: String.UTF8View.Index?
        for modifier in colorModifiers {
            if let matched = matchBytes(modifier, in: utf8, at: afterDot) {
                afterName = matched
                break
            }
        }
        guard let afterName else { return nil }
        let openParen = skipWhitespace(in: text, utf8: utf8, from: afterName)
        guard openParen < end, utf8[openParen] == 40 else { return nil }
        var cur = utf8.index(after: openParen)
        while cur < end {
            let byte = utf8[cur]
            if byte == 41 || byte == 10 { return nil }
            if byte == 46 {
                let identStart = utf8.index(after: cur)
                if let match = scanIdentifier(in: utf8, from: identStart) {
                    return match
                }
            }
            utf8.formIndex(after: &cur)
        }
        return nil
    }

    private static func scanNamedColor(in text: String, utf8: String.UTF8View, from start: String.UTF8View.Index) -> (String, String.UTF8View.Index)? {
        let end = utf8.endIndex
        guard let afterColor = matchBytes(colorKeyword, in: utf8, at: start) else { return nil }
        let colonIdx = skipWhitespace(in: text, utf8: utf8, from: afterColor)
        guard colonIdx < end, utf8[colonIdx] == 58 else { return nil }
        let dotIdx = skipWhitespace(in: text, utf8: utf8, from: utf8.index(after: colonIdx))
        guard dotIdx < end, utf8[dotIdx] == 46 else { return nil }
        return scanIdentifier(in: utf8, from: utf8.index(after: dotIdx))
    }

    private static func scanHexLiteral(in utf8: String.UTF8View, from quoteIdx: String.UTF8View.Index) -> (String, String.UTF8View.Index)? {
        let end = utf8.endIndex
        let hashIdx = utf8.index(after: quoteIdx)
        guard hashIdx < end, utf8[hashIdx] == 35 else { return nil }
        var cur = utf8.index(after: hashIdx)
        var digits = 0
        while cur < end, isHexDigit(utf8[cur]) {
            digits += 1
            if digits > 8 { return nil }
            utf8.formIndex(after: &cur)
        }
        guard (digits == 6 || digits == 8), cur < end, utf8[cur] == 34 else { return nil }
        return (String(decoding: utf8[hashIdx..<cur], as: UTF8.self), utf8.index(after: cur))
    }

    private static func scanImageCall(in text: String, utf8: String.UTF8View, from start: String.UTF8View.Index) -> (String, String.UTF8View.Index)? {
        let end = utf8.endIndex
        var afterName: String.UTF8View.Index?
        for callName in imageCallNames {
            if let matched = matchBytes(callName, in: utf8, at: start) {
                afterName = matched
                break
            }
        }
        guard let afterName else { return nil }
        let openParen = skipWhitespace(in: text, utf8: utf8, from: afterName)
        guard openParen < end, utf8[openParen] == 40 else { return nil }
        var cur = skipWhitespace(in: text, utf8: utf8, from: utf8.index(after: openParen))
        if let afterLabel = matchBytes(nameKeyword, in: utf8, at: cur) {
            let colonIdx = skipWhitespace(in: text, utf8: utf8, from: afterLabel)
            if colonIdx < end, utf8[colonIdx] == 58 {
                cur = skipWhitespace(in: text, utf8: utf8, from: utf8.index(after: colonIdx))
            }
        }
        guard cur < end, utf8[cur] == 34 else { return nil }
        let valueStart = utf8.index(after: cur)
        cur = valueStart
        while cur < end {
            let byte = utf8[cur]
            if byte == 34 {
                guard cur > valueStart else { return nil }
                return (String(decoding: utf8[valueStart..<cur], as: UTF8.self), utf8.index(after: cur))
            }
            if byte == 10 || byte == 92 { return nil }
            utf8.formIndex(after: &cur)
        }
        return nil
    }
}
