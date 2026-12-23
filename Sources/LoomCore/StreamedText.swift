import Foundation

public enum LoomStreamedText {
    public static func sharedPrefix(_ old: String, _ new: String) -> Int {
        var a = old
        var b = new
        return a.withUTF8 { ab in
            b.withUTF8 { bb in
                let limit = min(ab.count, bb.count)
                var i = 0
                var utf16 = 0
                var lastSpaceEnd = 0
                while i < limit {
                    let x = ab[i]
                    if x != bb[i] { return lastSpaceEnd }
                    if x < 0x80 {
                        utf16 += 1
                        if x == 32 { lastSpaceEnd = utf16 }
                    } else if x >= 0xF0 {
                        utf16 += 2
                    } else if x >= 0xC0 {
                        utf16 += 1
                    }
                    i += 1
                }
                return ab.count <= bb.count ? utf16 : lastSpaceEnd
            }
        }
    }

    private struct OutlineCursor {
        private let utf16: String.UTF16View
        private var index: String.UTF16View.Index
        private var replay: String.UTF16View.Index?
        private var replayEnd: String.UTF16View.Index

        init(_ text: String) {
            utf16 = text.utf16
            index = utf16.startIndex
            replayEnd = index
        }

        @inline(__always)
        private static func isDigit(_ unit: UInt16) -> Bool {
            (48...57).contains(unit) || (0x660...0x669).contains(unit) || (0x6F0...0x6F9).contains(unit)
        }

        @inline(__always)
        private static func isNumericPunct(_ unit: UInt16) -> Bool {
            unit == 46 || unit == 44 || unit == 58 || unit == 0x66B || unit == 0x66C
        }

        mutating func next() -> UInt16? {
            if let r = replay {
                let unit = utf16[r]
                let nextIndex = utf16.index(after: r)
                replay = nextIndex == replayEnd ? nil : nextIndex
                return unit
            }
            guard index != utf16.endIndex else { return nil }
            let unit = utf16[index]
            let isD = Self.isDigit(unit)
            guard isD || Self.isNumericPunct(unit) else {
                index = utf16.index(after: index)
                return unit
            }
            let start = index
            var hasDigit = isD
            index = utf16.index(after: index)
            while index != utf16.endIndex {
                let nextUnit = utf16[index]
                let d = Self.isDigit(nextUnit)
                if d || Self.isNumericPunct(nextUnit) {
                    hasDigit = hasDigit || d
                    index = utf16.index(after: index)
                } else {
                    break
                }
            }
            if hasDigit { return 0 }
            replayEnd = index
            let first = utf16[start]
            let second = utf16.index(after: start)
            replay = second == replayEnd ? nil : second
            return first
        }
    }

    public static func isNumericUpdate(_ old: String, _ new: String) -> Bool {
        guard old != new else { return false }
        var a = OutlineCursor(old)
        var b = OutlineCursor(new)
        while true {
            let x = a.next()
            let y = b.next()
            if x != y { return false }
            if x == nil { return true }
        }
    }
}
