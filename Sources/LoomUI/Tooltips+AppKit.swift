#if os(macOS)
import LoomPlatform

extension LoomView: NSViewToolTipOwner {
    public func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        tooltipTexts[tag] ?? ""
    }
}
#endif
