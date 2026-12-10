#if canImport(CoreText)
import LoomPlatform
import CoreText

package enum LoomTextKeys {
    package static let ink = NSAttributedString.Key("LoomInk")
    package static let underline = NSAttributedString.Key("LoomUnderline")
    package static let legacyStrike = NSAttributedString.Key("LoomLegacyStrike")
    package static let truncationToken = NSAttributedString.Key("LoomTruncationToken")

    fileprivate static func color(_ color: LoomCGColor) -> LoomColor {
        let made: LoomColor? = LoomColor(cgColor: color)
        return made ?? LoomColor.textColor
    }
}

package struct LoomTextAttributes {
    private(set) var values: [NSAttributedString.Key: Any]

    private static let contextInk = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)

    package init(font: LoomFont) {
        values = [.font: font, Self.contextInk: true]
    }

    package mutating func strike() {
        values[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
    }

    package mutating func legacyStrike(_ font: LoomFont) {
        values[LoomTextKeys.legacyStrike] = NSNumber(value: Double(LoomTextFont(font).capHeight))
    }

    package mutating func underline() {
        values[LoomTextKeys.underline] = true
    }

    package mutating func truncationToken() {
        values[LoomTextKeys.truncationToken] = true
    }

    package mutating func ink(_ index: Int, _ color: LoomCGColor) {
        values.removeValue(forKey: Self.contextInk)
        values[.foregroundColor] = LoomTextKeys.color(color)
        values[LoomTextKeys.ink] = index
    }
}

package struct LoomStyledText {
    package let ns: NSAttributedString

    package init(_ text: String, _ attributes: LoomTextAttributes) {
        ns = NSAttributedString(string: text, attributes: attributes.values)
    }

    package init(_ ns: NSAttributedString) {
        self.ns = ns
    }

    package var length: Int { ns.length }

    package var string: String { ns.string }

    package var hasStrike: Bool {
        var found = false
        ns.enumerateAttribute(.strikethroughStyle, in: NSRange(location: 0, length: ns.length), options: []) { value, _, stop in
            if value != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    package func ink(near index: Int) -> Int {
        var ink: Int?
        ns.enumerateAttribute(LoomTextKeys.ink, in: NSRange(location: 0, length: index + 1), options: .reverse) { value, _, stop in
            if let index = value as? Int {
                ink = index
                stop.pointee = true
            }
        }
        if let ink { return ink }
        let tail = NSRange(location: index + 1, length: ns.length - index - 1)
        ns.enumerateAttribute(LoomTextKeys.ink, in: tail) { value, _, stop in
            if let index = value as? Int {
                ink = index
                stop.pointee = true
            }
        }
        return ink ?? 0
    }
}

package struct LoomStyledTextBuilder {
    package let ns: NSMutableAttributedString

    private static let contextInk = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)

    package init(_ text: String, _ attributes: LoomTextAttributes) {
        ns = NSMutableAttributedString(string: text, attributes: attributes.values)
    }

    package var length: Int { ns.length }

    package var text: LoomStyledText { LoomStyledText(ns) }

    package func setBaseInk(_ index: Int, _ color: LoomCGColor) {
        let all = NSRange(location: 0, length: ns.length)
        ns.removeAttribute(Self.contextInk, range: all)
        setInk(index, color, in: all)
    }

    package func setInk(_ index: Int, _ color: LoomCGColor, in range: NSRange) {
        ns.addAttribute(.foregroundColor, value: LoomTextKeys.color(color), range: range)
        ns.addAttribute(LoomTextKeys.ink, value: index, range: range)
    }

    package func hide(_ range: NSRange) {
        ns.addAttribute(.foregroundColor, value: LoomColor.clear, range: range)
        ns.removeAttribute(LoomTextKeys.ink, range: range)
    }

    package func setFont(_ font: LoomFont, in range: NSRange) {
        ns.addAttribute(.font, value: font, range: range)
    }

    package func strike(_ range: NSRange) {
        ns.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
    }

    package func underline(_ range: NSRange) {
        ns.addAttribute(LoomTextKeys.underline, value: true, range: range)
    }

    package func kern(at index: Int) -> CGFloat {
        (ns.attribute(.kern, at: index, effectiveRange: nil) as? CGFloat) ?? 0
    }

    package func setKern(_ kern: CGFloat, in range: NSRange) {
        ns.addAttribute(.kern, value: kern, range: range)
    }

    package func width(of range: NSRange) -> CGFloat {
        LoomTextShaper.line(ns.attributedSubstring(from: range)).width
    }
}

extension LoomTextShaper {
    package init(_ text: LoomStyledText) {
        self.init(text.ns)
    }

    package static func line(_ text: LoomStyledText) -> LoomTextLine {
        line(text.ns)
    }
}
#endif
