import AppKit
import CoreText

struct LoomTextAttributes {
    private(set) var values: [NSAttributedString.Key: Any]

    private static let contextInk = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)

    init(font: NSFont) {
        values = [.font: font, Self.contextInk: true]
    }

    mutating func strike() {
        values[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
    }

    mutating func legacyStrike(_ font: NSFont) {
        values[LoomLegacyStrike.key] = LoomLegacyStrike.cap(font)
    }

    mutating func underline() {
        values[TextBox.underlineKey] = true
    }

    mutating func truncationToken() {
        values[TextBox.truncationTokenKey] = true
    }

    mutating func ink(_ index: Int, _ color: CGColor) {
        values.removeValue(forKey: Self.contextInk)
        values[.foregroundColor] = NSColor(cgColor: color) ?? NSColor.textColor
        values[TextBox.inkKey] = index
    }
}

struct LoomStyledText {
    let ns: NSAttributedString

    init(_ text: String, _ attributes: LoomTextAttributes) {
        ns = NSAttributedString(string: text, attributes: attributes.values)
    }

    init(_ ns: NSAttributedString) {
        self.ns = ns
    }

    var length: Int { ns.length }

    var string: String { ns.string }

    var hasStrike: Bool {
        var found = false
        ns.enumerateAttribute(.strikethroughStyle, in: NSRange(location: 0, length: ns.length), options: []) { value, _, stop in
            if value != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    func ink(near index: Int) -> Int {
        var ink: Int?
        ns.enumerateAttribute(TextBox.inkKey, in: NSRange(location: 0, length: index + 1), options: .reverse) { value, _, stop in
            if let index = value as? Int {
                ink = index
                stop.pointee = true
            }
        }
        if let ink { return ink }
        let tail = NSRange(location: index + 1, length: ns.length - index - 1)
        ns.enumerateAttribute(TextBox.inkKey, in: tail) { value, _, stop in
            if let index = value as? Int {
                ink = index
                stop.pointee = true
            }
        }
        return ink ?? 0
    }
}

struct LoomStyledTextBuilder {
    let ns: NSMutableAttributedString

    private static let contextInk = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)

    init(_ text: String, _ attributes: LoomTextAttributes) {
        ns = NSMutableAttributedString(string: text, attributes: attributes.values)
    }

    var length: Int { ns.length }

    var text: LoomStyledText { LoomStyledText(ns) }

    func setBaseInk(_ index: Int, _ color: CGColor) {
        let all = NSRange(location: 0, length: ns.length)
        ns.removeAttribute(Self.contextInk, range: all)
        setInk(index, color, in: all)
    }

    func setInk(_ index: Int, _ color: CGColor, in range: NSRange) {
        ns.addAttribute(.foregroundColor, value: NSColor(cgColor: color) ?? NSColor.textColor, range: range)
        ns.addAttribute(TextBox.inkKey, value: index, range: range)
    }

    func hide(_ range: NSRange) {
        ns.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
        ns.removeAttribute(TextBox.inkKey, range: range)
    }

    func setFont(_ font: NSFont, in range: NSRange) {
        ns.addAttribute(.font, value: font, range: range)
    }

    func strike(_ range: NSRange) {
        ns.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
    }

    func underline(_ range: NSRange) {
        ns.addAttribute(TextBox.underlineKey, value: true, range: range)
    }

    func kern(at index: Int) -> CGFloat {
        (ns.attribute(.kern, at: index, effectiveRange: nil) as? CGFloat) ?? 0
    }

    func setKern(_ kern: CGFloat, in range: NSRange) {
        ns.addAttribute(.kern, value: kern, range: range)
    }

    func width(of range: NSRange) -> CGFloat {
        LoomTextShaper.line(ns.attributedSubstring(from: range)).width
    }
}

extension LoomTextShaper {
    init(_ text: LoomStyledText) {
        self.init(text.ns)
    }

    static func line(_ text: LoomStyledText) -> LoomTextLine {
        line(text.ns)
    }
}
