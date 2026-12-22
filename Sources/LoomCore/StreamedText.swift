import Foundation

public enum LoomStreamedText {
    public static func sharedPrefix(_ old: String, _ new: String) -> Int {
        let previous = Array(old.utf16)
        let next = Array(new.utf16)
        var prefix = 0
        while prefix < min(previous.count, next.count), previous[prefix] == next[prefix] { prefix += 1 }
        if prefix < previous.count {
            while prefix > 0, next[prefix - 1] != 32 { prefix -= 1 }
        }
        return prefix
    }

    public static func isNumericUpdate(_ old: String, _ new: String) -> Bool {
        func outline(_ text: String) -> [UInt16] {
            var result: [UInt16] = []
            var inNumber = false
            for unit in text.utf16 {
                let isNumber = (48...57).contains(unit) || (0x660...0x669).contains(unit) || (0x6F0...0x6F9).contains(unit)
                    || unit == 46 || unit == 44 || unit == 58
                if !isNumber { result.append(unit) }
                else if !inNumber { result.append(0) }
                inNumber = isNumber
            }
            return result
        }
        return old != new && outline(old) == outline(new)
    }
}
