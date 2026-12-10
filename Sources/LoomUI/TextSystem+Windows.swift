#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension TextSystem {
    static func measureFieldMetrics(_ font: LoomFont) -> (height: CGFloat, baseline: CGFloat) {
        (height: ceil(font.ascent + font.descent), baseline: ceil(font.ascent))
    }
}
#endif
