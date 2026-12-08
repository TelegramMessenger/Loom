#if canImport(CoreText) || os(Windows)
import Foundation
import LoomGeometry

extension LoomTextFont {
    package var lineHeight: CGFloat { floor(ascent + descent) }
    package var spacing: CGFloat { floor(lineHeight * 0.12) }
}
#endif
