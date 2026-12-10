import Foundation
import LoomGeometry

package struct LoomTextExtent {
    package var lower: CGFloat
    package var upper: CGFloat

    package init(lower: CGFloat, upper: CGFloat) {
        self.lower = lower
        self.upper = upper
    }
}

package struct LoomTextCarets {
    package var primary: CGFloat
    package var secondary: CGFloat

    package init(primary: CGFloat, secondary: CGFloat) {
        self.primary = primary
        self.secondary = secondary
    }
}

package struct LoomTextLineMetrics {
    package var width: CGFloat
    package var ascent: CGFloat
    package var descent: CGFloat
    package var leading: CGFloat

    package init(width: CGFloat, ascent: CGFloat, descent: CGFloat, leading: CGFloat) {
        self.width = width
        self.ascent = ascent
        self.descent = descent
        self.leading = leading
    }
}

package enum LoomTextTruncation {
    case start
    case middle
    case end

    package init(code: Int) {
        self = code == 1 ? .middle : (code == 2 ? .start : .end)
    }
}
