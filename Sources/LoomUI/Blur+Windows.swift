#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomBlur {
    static func filter(_ radius: CGFloat) -> NSObject { NSNumber(value: Double(radius)) }
}
#endif
