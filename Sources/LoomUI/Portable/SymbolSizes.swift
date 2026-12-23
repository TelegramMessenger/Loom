import Foundation

final class LoomSymbolSizes {
    private struct Key: Hashable {
        let name: String
        let size: CGFloat
        let weight: String
    }

    private let limit: Int
    private let lock = NSLock()
    private var known: [Key: CGSize] = [:]

    init(limit: Int = 256) { self.limit = limit }

    func size(name: String, size: CGFloat, weight: String, measure: () -> CGSize?) -> CGSize? {
        let key = Key(name: name, size: size, weight: weight)
        if let found = lock.withLock({ known[key] }) { return found }
        guard let made = measure(), made.width > 0, made.height > 0 else { return nil }
        lock.withLock {
            if known.count >= limit { known.removeAll() }
            known[key] = made
        }
        return made
    }
}
