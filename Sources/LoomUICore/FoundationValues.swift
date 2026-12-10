#if os(Windows)
import Foundation
import LoomGeometry

public func arc4random() -> UInt32 { UInt32.random(in: .min ... .max) }

public func arc4random_uniform(_ bound: UInt32) -> UInt32 { bound == 0 ? 0 : UInt32.random(in: 0 ..< bound) }

public struct CGVector: Hashable, Sendable {
    public var dx: CGFloat
    public var dy: CGFloat

    public init(dx: CGFloat, dy: CGFloat) {
        self.dx = dx
        self.dy = dy
    }
}

extension NSAttributedString.Key {
    public static let font = NSAttributedString.Key("NSFont")
    public static let foregroundColor = NSAttributedString.Key("NSColor")
    public static let link = NSAttributedString.Key("NSLink")
}
#endif
