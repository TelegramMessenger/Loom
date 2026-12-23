import Foundation

package enum LoomViewChange {
    package enum Size: Equatable {
        case height(from: CGFloat, to: CGFloat)
        case bounds(from: CGRect, to: CGRect)
    }

    package enum Frame: Equatable {
        case none
        case jump
        case run(completesWithSize: Bool)
    }

    package static func completesNow(animated: Bool, hasLayer: Bool) -> Bool {
        !animated || !hasLayer
    }

    package static func origin(_ current: CGPoint, animated: Bool, keepsMoving: Bool, isMoving: Bool, shown: () -> CGPoint?) -> CGPoint? {
        guard animated || (keepsMoving && isMoving) else { return nil }
        return isMoving ? shown() ?? current : current
    }

    package static func size(_ bounds: CGRect, to size: CGSize, shown: CGSize?) -> Size {
        let start = CGRect(origin: bounds.origin, size: shown ?? bounds.size)
        return start.width == size.width
            ? .height(from: start.height, to: size.height)
            : .bounds(from: start, to: CGRect(origin: .zero, size: size))
    }

    package static func frame(_ current: CGRect, to target: CGRect, animated: Bool) -> Frame {
        guard current != target else { return .none }
        return animated ? .run(completesWithSize: current.size != target.size) : .jump
    }
}
