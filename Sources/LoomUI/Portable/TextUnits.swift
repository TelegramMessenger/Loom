import Foundation

enum TextUnits {
    static func word(in string: NSString, at startIndex: Int) -> NSRange? {
        let alphanumerics = CharacterSet.alphanumerics
        func isWordUnit(_ unit: unichar) -> Bool {
            let scalar = Unicode.Scalar(unit) ?? "\u{FFFD}"
            return scalar == "_" || scalar == "\u{FFFD}" || alphanumerics.contains(scalar)
        }

        let initial = string.character(at: startIndex)
        let single = NSRange(location: startIndex, length: 1)
        guard isWordUnit(initial) else { return single }
        if Unicode.Scalar(initial) == nil, string.substring(with: single).isEmpty { return nil }

        var first = startIndex
        var end = startIndex + 1
        let length = string.length
        while first > 0, isWordUnit(string.character(at: first - 1)) { first -= 1 }
        while end < length, isWordUnit(string.character(at: end)) { end += 1 }
        return NSRange(location: first, length: end - first)
    }

    static func paragraph(in string: NSString, at startIndex: Int) -> NSRange {
        let length = string.length
        let lineFeed: unichar = 0x0A
        var first = startIndex
        var last = startIndex
        var firstFound = false
        var lastFound = false
        while (first > 0 && !firstFound) || (last < length - 1 && !lastFound) {
            if !firstFound {
                firstFound = string.character(at: first) == lineFeed
                if first > 0, !firstFound { first -= 1 }
            }
            if !lastFound {
                lastFound = string.character(at: last) == lineFeed
                if last < length - 1, !lastFound { last += 1 }
            }
        }
        if lastFound { last = max(min(last, length - 1) - 1, 0) }
        if firstFound { first = min(first + 1, length - 1) }
        let location = max(0, min(first, length))
        return NSRange(location: location, length: max(0, min(last + 1 - first, length - location)))
    }
}
