import Foundation

struct LoomCheckboxState: Equatable {
    enum Motion: Equatable {
        case instant
        case play
        case redirect
    }

    private(set) var selected = false
    private(set) var configured = false
    private(set) var pivot = CGPoint.zero

    var opacity: Float { selected ? 1 : 0 }

    mutating func move(pivot next: CGPoint) -> Bool {
        guard next != pivot else { return false }
        pivot = next
        return true
    }

    mutating func configure(_ on: Bool, isMoving: () -> Bool) -> Motion? {
        defer { configured = true }
        return select(on, animated: configured, isMoving: isMoving)
    }

    mutating func select(_ on: Bool, animated: Bool, isMoving: () -> Bool) -> Motion? {
        guard on != selected else { return nil }
        selected = on
        guard animated else { return .instant }
        return isMoving() ? .redirect : .play
    }

    mutating func reset() {
        configured = false
        selected = false
    }
}
