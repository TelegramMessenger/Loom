#if os(Windows)
import Foundation
import LoomPlatform

extension LoomView: LoomToolTipOwner {
    package func view(_ view: LoomPlatformView, stringForToolTip tag: LoomPlatformView.ToolTipTag, point: CGPoint) -> String {
        tooltipTexts[tag] ?? ""
    }
}
#endif
