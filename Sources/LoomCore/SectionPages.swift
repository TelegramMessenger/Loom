import Foundation
import LoomGeometry

public struct LoomSectionPages: Equatable, Sendable {
    public enum Placement: Equatable, Sendable {
        case detached
        case parked
        case page
    }

    public private(set) var count: Int
    public private(set) var selected: Int
    public private(set) var order: [Int] = []
    public private(set) var offset: CGFloat = 0
    public private(set) var generation = 0
    private var parked: Int?
    private var stamps: [Int]

    public init(count: Int, selected: Int) {
        self.count = max(1, count)
        self.selected = max(0, min(selected, self.count - 1))
        stamps = Array(repeating: 0, count: self.count)
    }

    public var others: [Int] { order.filter { $0 != selected } }
    public var distant: [Int] { order.filter { abs($0 - selected) > 1 } }

    public func contains(_ index: Int) -> Bool { index >= 0 && index < count }
    public func isAttached(_ index: Int) -> Bool { order.contains(index) }

    public func placement(of index: Int) -> Placement {
        guard isAttached(index) else { return .detached }
        return parked == index ? .parked : .page
    }

    public func frame(of index: Int, size: CGSize, rightToLeft: Bool) -> CGRect {
        let x = CGFloat(max(-1, min(1, index - selected))) * size.width + offset
        return CGRect(x: rightToLeft ? -x : x, y: 0, width: size.width, height: size.height)
    }

    public func position(width: CGFloat) -> CGFloat {
        guard width > 0 else { return CGFloat(selected) }
        return CGFloat(selected) - offset / width
    }

    public func neighbor(towards delta: CGFloat) -> Int? {
        let index = delta > 0 ? selected - 1 : selected + 1
        return contains(index) ? index : nil
    }

    public func target(width: CGFloat, velocity: CGFloat) -> Int {
        LoomPagingState.target(selected: selected, offset: Double(offset), width: Double(width), velocity: Double(velocity))
    }

    public func slot(_ index: Int) -> String { "page:\(index):\(stamps[index])" }
    public func index(ofSlot name: String) -> Int? { order.first { slot($0) == name } }

    public mutating func replaceContent(at index: Int) { stamps[index] += 1 }

    public mutating func attach(_ index: Int, parked: Bool) {
        if parked { self.parked = index }
        if index != selected, let position = order.firstIndex(of: selected) {
            order.insert(index, at: position)
        } else {
            order.append(index)
        }
    }

    public mutating func detach(_ index: Int) {
        order.removeAll { $0 == index }
        if parked == index { parked = nil }
    }

    public mutating func interrupt() { generation += 1 }

    public mutating func beginSettle() -> Int {
        interrupt()
        parked = nil
        return generation
    }

    public mutating func catchSettle(at shown: CGFloat?, rightToLeft: Bool) {
        _ = beginSettle()
        if let shown { offset = rightToLeft ? -shown : shown }
    }

    public mutating func select(_ index: Int) -> Bool {
        guard index != selected else { return false }
        selected = index
        return true
    }

    public mutating func center() { offset = 0 }

    public mutating func restart(count: Int, selected: Int) {
        let generation = generation
        self = LoomSectionPages(count: count, selected: selected)
        self.generation = generation
    }

    public mutating func track(_ delta: CGFloat, width: CGFloat) -> Int? {
        offset = CGFloat(LoomPagingState.offset(Double(offset), adding: Double(delta), selected: selected, count: count, width: Double(width)))
        if let neighbor = LoomPagingState.neighbor(of: selected, offset: Double(offset)), !isAttached(neighbor) { return neighbor }
        parked = nil
        return nil
    }

    public static func mounts(_ mounted: [Bool]) -> [(page: Int, above: Int)] {
        mounted.indices.compactMap { page in
            guard !mounted[page], let above = mounted[(page + 1)...].firstIndex(of: true) else { return nil }
            return (page, above)
        }
    }
}
