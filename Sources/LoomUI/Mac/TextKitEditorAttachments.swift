import AppKit

public final class LoomTextInlineAttachment: NSTextAttachment {
    public let identifier: String
    public let size: CGSize
    public let baselineOffset: CGFloat
    public let text: String
    public let payload: Any?

    public init(identifier: String, size: CGSize, baselineOffset: CGFloat = 0, text: String, payload: Any? = nil) {
        self.identifier = identifier
        self.size = size
        self.baselineOffset = baselineOffset
        self.text = text
        self.payload = payload
        super.init(data: nil, ofType: nil)
        bounds = CGRect(x: 0, y: -baselineOffset, width: size.width, height: size.height)
        attachmentCell = LoomInlineAttachmentCell(size: size, baselineOffset: baselineOffset)
    }

    public required init?(coder: NSCoder) {
        return nil
    }

    public override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect, glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
        CGRect(x: 0, y: -baselineOffset, width: size.width, height: size.height)
    }

    public override func image(forBounds imageBounds: CGRect, textContainer: NSTextContainer?, characterIndex charIndex: Int) -> NSImage? {
        nil
    }
}

final class LoomInlineAttachmentCell: NSTextAttachmentCell {
    private let size: CGSize
    private let offset: CGFloat

    init(size: CGSize, baselineOffset: CGFloat) {
        self.size = size
        offset = baselineOffset
        super.init(imageCell: nil)
    }

    required init(coder: NSCoder) {
        size = .zero
        offset = 0
        super.init(coder: coder)
    }

    override func cellSize() -> NSSize { size }
    override func cellBaselineOffset() -> NSPoint { NSPoint(x: 0, y: -offset) }
}

public struct LoomTextAttachmentFrame: Equatable {
    public let attachment: LoomTextInlineAttachment
    public let range: NSRange
    public let frame: CGRect

    public static func == (lhs: LoomTextAttachmentFrame, rhs: LoomTextAttachmentFrame) -> Bool {
        lhs.attachment === rhs.attachment && lhs.range == rhs.range && lhs.frame == rhs.frame
    }
}

extension LoomTextKitEditor {
    public func attachmentString(_ attachment: LoomTextInlineAttachment) -> NSAttributedString {
        var attributes = typingAttributes
        attributes[.attachment] = attachment
        return NSAttributedString(string: "\u{FFFC}", attributes: attributes)
    }

    @discardableResult
    public func insertAttachment(_ attachment: LoomTextInlineAttachment) -> Bool {
        unmark()
        return edit(.other, replacing: selection, with: attachmentString(attachment), checks: true)
    }

    public var attachmentFrames: [LoomTextAttachmentFrame] {
        let length = textStorage.length
        guard length > 0 else { return [] }
        layoutManager.ensureLayout(for: textContainer)
        var frames: [LoomTextAttachmentFrame] = []
        textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: length), options: []) { value, range, _ in
            guard let attachment = value as? LoomTextInlineAttachment else { return }
            for index in range.location..<NSMaxRange(range) {
                let glyph = layoutManager.glyphIndexForCharacter(at: index)
                guard glyph < layoutManager.numberOfGlyphs else { continue }
                let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let position = layoutManager.location(forGlyphAt: glyph)
                let frame = CGRect(x: line.minX + position.x + textInset.width,
                                   y: line.minY + position.y - attachment.size.height + textOriginY,
                                   width: attachment.size.width, height: attachment.size.height)
                frames.append(LoomTextAttachmentFrame(attachment: attachment, range: NSRange(location: index, length: 1), frame: frame))
            }
        }
        return frames
    }

    public func plainString(in range: NSRange) -> String {
        let clamped = clamp(range)
        let result = NSMutableString(string: (textStorage.string as NSString).substring(with: clamped))
        var replacements: [(NSRange, String)] = []
        textStorage.enumerateAttribute(.attachment, in: clamped, options: []) { value, range, _ in
            guard let attachment = value as? LoomTextInlineAttachment else { return }
            replacements.append((NSRange(location: range.location - clamped.location, length: range.length), String(repeating: attachment.text, count: range.length)))
        }
        for (range, text) in replacements.reversed() { result.replaceCharacters(in: range, with: text) }
        return result as String
    }

    func exportedText(in range: NSRange) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: textStorage.attributedSubstring(from: range))
        var replacements: [(NSRange, NSAttributedString)] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length), options: []) { value, range, _ in
            guard let attachment = value as? LoomTextInlineAttachment else { return }
            var attributes = text.attributes(at: range.location, effectiveRange: nil)
            attributes.removeValue(forKey: .attachment)
            replacements.append((range, NSAttributedString(string: String(repeating: attachment.text, count: range.length), attributes: attributes)))
        }
        for (range, replacement) in replacements.reversed() { text.replaceCharacters(in: range, with: replacement) }
        return text
    }

    func reportAttachmentFrames() {
        guard let onAttachmentFrames else { return }
        let frames = attachmentFrames
        guard frames != lastAttachmentFrames else { return }
        lastAttachmentFrames = frames
        onAttachmentFrames(frames)
    }
}
