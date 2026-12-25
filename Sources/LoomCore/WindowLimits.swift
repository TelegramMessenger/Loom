import Foundation
import LoomGeometry

public struct LoomWindowLimits: Equatable {
    public var minimum = CGSize.zero
    public var maximum = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
    public var aspectRatio = CGSize.zero

    public init() {}

    public var isOnlyLeast: Bool { maximum == Self().maximum && (aspectRatio.width <= 0 || aspectRatio.height <= 0) }

    public func settled(_ frame: CGRect, from start: CGRect?) -> CGRect {
        func leads(_ first: CGFloat, _ last: CGFloat) -> Bool { abs(first) - abs(last) > 0.1 }
        let size = allowed(frame.size, from: start?.size), start = start ?? frame
        let holdsRight = leads(frame.minX - start.minX, frame.maxX - start.maxX), holdsBottom = leads(frame.minY - start.minY, frame.maxY - start.maxY)
        return CGRect(x: holdsRight ? frame.maxX - size.width : frame.minX, y: holdsBottom ? frame.maxY - size.height : frame.minY, width: size.width, height: size.height)
    }

    private func allowed(_ size: CGSize, from start: CGSize?) -> CGSize {
        func clamped(_ value: CGFloat, _ least: CGFloat, _ most: CGFloat) -> CGFloat { max(least, min(most, value)) }
        guard aspectRatio.width > 0, aspectRatio.height > 0 else {
            return CGSize(width: clamped(size.width, minimum.width, maximum.width), height: clamped(size.height, minimum.height, maximum.height))
        }
        let ratio = aspectRatio.width / aspectRatio.height
        func isWithin(_ value: CGFloat, _ least: CGFloat, _ most: CGFloat) -> Bool { value > least - 0.5 && value < most + 0.5 }
        let isRounded = min(abs(size.width / ratio - size.height), abs(size.height * ratio - size.width)) <= 1
        if isRounded, isWithin(size.width, minimum.width, maximum.width), isWithin(size.height, minimum.height, maximum.height) { return size }
        let followsWidth = start.map { abs(size.width - $0.width) >= abs(size.height - $0.height) * ratio } ?? (size.width <= size.height * ratio)
        let width = clamped(followsWidth ? size.width : size.height * ratio, max(minimum.width, minimum.height * ratio), min(maximum.width, maximum.height * ratio))
        return CGSize(width: width.rounded(), height: (width / ratio).rounded())
    }
}
