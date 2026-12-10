#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

final class LoomFieldView: LoomPlatformView {
    var stringValue = "" { didSet { if stringValue != oldValue { needsDisplay = true } } }
    var placeholderAttributedString: NSAttributedString? { didSet { needsDisplay = true } }
    var font: LoomFont? { didSet { needsDisplay = true } }
    var textColor: LoomColor? { didSet { needsDisplay = true } }
    var isEnabled = true
    var wraps = false

    var intrinsicContentSize: CGSize {
        let font = font ?? .systemFont(ofSize: 13)
        return CGSize(width: -1, height: ceil(font.ascent + font.descent))
    }

    func currentEditor() -> LoomResponder? {
        window?.firstResponder === self ? self : nil
    }

    @discardableResult
    func abortEditing() -> Bool { false }

    override func draw(_ dirtyRect: CGRect, in context: LoomCGContext) {
        let placeholder = stringValue.isEmpty ? placeholderAttributedString : nil
        let text = placeholder?.string ?? stringValue
        guard !text.isEmpty, let font else { return }
        var color = textColor
        if let placeholder { color = placeholder.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? LoomColor }
        let style = LoomTextStyle(font: font, ink: .color((color ?? .textColor).cgColor))
        let lines = (wraps ? text.components(separatedBy: "\n") : [text]).map { LoomTextLine($0, style: style) }
        let lineHeight = ceil(font.ascent + font.descent)
        if layer?.contentsAreFlipped() == true {
            context.translateBy(x: 0, y: bounds.height)
            context.scaleBy(x: 1, y: -1)
        }
        var baseline = (wraps ? bounds.height : (bounds.height + lineHeight) / 2) - ceil(font.ascent)
        for line in lines {
            context.textPosition = CGPoint(x: 0, y: baseline)
            line.draw(in: context)
            baseline -= lineHeight
        }
    }
}
#endif
