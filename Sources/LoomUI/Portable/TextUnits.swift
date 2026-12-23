import Foundation

enum TextUnits {
    static func word(in string: NSString, at startIndex: Int) -> NSRange? {
        func valid(_ c: String) -> Bool {
            let tidy = c.trimmingCharacters(in: .alphanumerics)
            return tidy == "" || tidy == "_" || tidy == "\u{FFFD}"
        }
        var prev = startIndex
        var next = startIndex
        var range = NSRange(location: startIndex, length: 1)
        let char = string.substring(with: range)
        if char == "" { return nil }
        while valid(char) {
            var prevValid = valid(string.substring(with: NSRange(location: prev, length: 1)))
            var nextValid = valid(string.substring(with: NSRange(location: next, length: 1)))
            if prevValid && prev > 0 { prev -= 1 }
            if nextValid && next < string.length - 1 { next += 1 }
            range.location = prevValid ? prev : prev + 1
            range.length = next - range.location
            if prev == 0 {
                prevValid = false
                if range.location == 0, !valid(string.substring(with: NSRange(location: 0, length: 1))) {
                    range.location = 1
                    range.length -= 1
                }
            }
            if next == string.length - 1 {
                nextValid = false
                if valid(string.substring(with: NSRange(location: next, length: 1))) { range.length += 1 }
            }
            if !prevValid && !nextValid { break }
            if prev == 0 && !nextValid { break }
        }
        return NSRange(location: max(range.location, 0), length: min(max(range.length, 0), string.length))
    }

    static func paragraph(in string: NSString, at startIndex: Int) -> NSRange {
        var first = startIndex
        var last = startIndex
        var firstFound = false
        var lastFound = false
        while (first > 0 && !firstFound) || (last < string.length - 1 && !lastFound) {
            firstFound = string.substring(with: NSRange(location: first, length: 1)) == "\n"
            lastFound = string.substring(with: NSRange(location: last, length: 1)) == "\n"
            if first > 0, !firstFound { first -= 1 }
            if last < string.length - 1, !lastFound { last += 1 }
        }
        if lastFound { last = max(min(last, string.length - 1) - 1, 0) }
        if firstFound { first = min(first + 1, string.length - 1) }
        let location = max(0, min(first, string.length))
        let length = max(0, min(last + 1 - first, string.length - location))
        return NSRange(location: location, length: length)
    }
}
