public struct LoomTimedWorkQueue<Work> {
    public private(set) var items: [(due: Double, work: Work)] = []

    public init() {}

    public var isEmpty: Bool { items.isEmpty }

    public mutating func append(_ work: Work, due: Double) {
        items.append((due, work))
    }

    public mutating func insert(_ work: Work, at now: Double) {
        var index = items.endIndex
        while index > items.startIndex, items[index - 1].due > now { index -= 1 }
        items.insert((now, work), at: index)
    }

    public mutating func takeDue(at now: Double) -> [Work] {
        guard !items.isEmpty else { return [] }
        var due: [Work] = []
        items.removeAll { item in
            guard item.due <= now else { return false }
            due.append(item.work)
            return true
        }
        return due
    }

    public mutating func removeAll() -> [(due: Double, work: Work)] {
        let pending = items
        items = []
        return pending
    }
}
