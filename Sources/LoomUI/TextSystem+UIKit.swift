#if os(iOS)
import LoomPlatform

extension TextSystem {
    static func measureFieldMetrics(_ font: LoomFont) -> (height: CGFloat, baseline: CGFloat) {
        let field = UITextField()
        field.borderStyle = .none
        field.font = font
        field.text = "Hg"
        let height = ceil(field.intrinsicContentSize.height)
        return (height: height, baseline: (height - font.lineHeight) / 2 + font.ascender)
    }
}
#endif
