#if os(macOS)
import LoomPlatform

extension TextSystem {
    static func measureFieldMetrics(_ font: LoomFont) -> (height: CGFloat, baseline: CGFloat) {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = font
        field.stringValue = "Hg"
        let height = ceil(field.intrinsicContentSize.height)
        field.frame = NSRect(x: 0, y: 0, width: 200, height: height)
        return (height: height, baseline: field.firstBaselineOffsetFromTop)
    }
}
#endif
