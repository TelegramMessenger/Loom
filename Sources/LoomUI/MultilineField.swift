import LoomPlatform
import LoomCore

enum LoomMultilineField {
    static let minimumHeight: CGFloat = 28
    static let horizontalInset: CGFloat = 8
    static let verticalInset: CGFloat = 6
    #if os(Windows)
    static let textPadding: CGFloat = 0
    #else
    static let textPadding: CGFloat = 2
    #endif

    static func applies(_ e: Element) -> Bool {
        e.kind == .textField && e.style.lineLimit >= 2 && !e.style.secure
    }

    static func lines(_ text: String, font: LoomFont, width: CGFloat, limit: Int) -> Int {
        guard !text.isEmpty else { return 1 }
        #if canImport(AppKit)
        let line = lineHeight(font)
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: max(1, width), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        var used = manager.usedRect(for: container).height
        if manager.extraLineFragmentTextContainer != nil { used = max(used, manager.extraLineFragmentRect.maxY) }
        let count = Int((used / max(1, line)).rounded())
        #else
        let count = LoomFieldLayout(text, style: LoomTextStyle(font: font), lineHeight: lineHeight(font), wrapping: max(1, width)).rows.count
        #endif
        return min(max(1, count), max(1, limit))
    }

    static func size(_ e: Element, font: LoomFont, maxWidth: CGFloat) -> CGSize {
        let width = maxWidth.isFinite ? maxWidth : 200
        let textWidth = width - 2 * horizontalInset - 2 * textPadding
        let count = lines(e.style.text, font: font, width: textWidth, limit: e.style.lineLimit)
        let height = max(minimumHeight, ceil(CGFloat(count) * lineHeight(font)) + 2 * verticalInset)
        return CGSize(width: width, height: height)
    }

    static func frame(in rect: CGRect) -> CGRect {
        CGRect(x: rect.minX + horizontalInset, y: rect.minY + verticalInset - 1, width: max(0, rect.width - 2 * horizontalInset), height: max(0, rect.height - 2 * verticalInset + 2))
    }
}
