import Foundation

public enum LoomInputEventsPolicy {
    private static let kinds: [Int: Int] = [
        1: 0, 6: 1, 2: 2, 3: 3, 7: 4, 4: 5, 25: 6, 27: 7, 26: 8,
        5: 9, 8: 10, 9: 11, 22: 12, 30: 13, 32: 14, 18: 15, 31: 16,
        10: 17, 11: 18, 12: 19, 34: 21
    ]

    public static func kindCode(rawValue: Int) -> Int {
        kinds[rawValue] ?? 20
    }

    public static func eventTypes(for kindCodes: Set<Int>) -> [Int] {
        kinds.compactMap { kindCodes.contains($0.value) ? $0.key : nil }
    }
}
