#if os(macOS)
import LoomPlatform

extension LoomView: NSViewToolTipOwner {
    public func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: CGPoint, userData data: UnsafeMutableRawPointer?) -> String {
        tooltipTexts[tag] ?? ""
    }

    func replaceTooltipRegions(_ removed: ArraySlice<Int>, with rects: [CGRect]) -> [Int] {
        for tag in removed { removeToolTip(tag) }
        return rects.map { addToolTip($0, owner: self, userData: nil) }
    }
}
#endif
