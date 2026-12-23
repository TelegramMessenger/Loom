import AppKit
import LoomCore

public enum LoomWritingDirection {
    private static let isolateInitiators = CharacterSet(charactersIn: "\u{2066}\u{2067}\u{2068}")
    private static let strongRightToLeftCharacter = "\u{05D0}"
    private static let initialPrefixLength = 64

    public static func resolvesRightToLeft(_ paragraph: String) -> Bool {
        let text = paragraph as NSString
        guard text.length > 0 else { return false }
        if text.rangeOfCharacter(from: isolateInitiators).location == NSNotFound {
            var prefixLength = initialPrefixLength
            while prefixLength < text.length {
                let prefix = text.substring(with: text.rangeOfComposedCharacterSequences(for: NSRange(location: 0, length: prefixLength)))
                if trailingSpaceIsRightToLeft(prefix) { return true }
                if !trailingSpaceIsRightToLeft(prefix + strongRightToLeftCharacter) { return false }
                prefixLength *= 2
            }
        }
        return trailingSpaceIsRightToLeft(paragraph)
    }

    private static func trailingSpaceIsRightToLeft(_ text: String) -> Bool {
        let probe = text + " "
        let trailingSpaceIndex = (probe as NSString).length - 1
        return LoomTypesetter.line(probe).directionRuns.first { NSLocationInRange(trailingSpaceIndex, $0.range) }?.isRightToLeft ?? false
    }

    public static func paragraphIsRightToLeft(_ textStorage: NSTextStorage, at index: Int) -> Bool? {
        let text = textStorage.string as NSString
        guard index >= 0, index <= text.length, text.length > 0 else { return nil }
        var start = 0
        var end = 0
        var contentsEnd = 0
        text.getParagraphStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: index, length: 0))
        guard end > start else { return nil }
        return paragraphIsRightToLeft(textStorage, contents: NSRange(location: start, length: contentsEnd - start), styleLocation: start)
    }

    private static func paragraphIsRightToLeft(_ textStorage: NSTextStorage, contents: NSRange, styleLocation: Int) -> Bool {
        let style = styleLocation < textStorage.length ? textStorage.attribute(.paragraphStyle, at: styleLocation, effectiveRange: nil) as? NSParagraphStyle : nil
        switch style?.baseWritingDirection {
        case .rightToLeft?: return true
        case .leftToRight?: return false
        default: return LoomWritingDirection.resolvesRightToLeft((textStorage.string as NSString).substring(with: contents))
        }
    }

    public static func alignParagraphs(_ textStorage: NSTextStorage, around editedRange: NSRange, interfaceRightToLeft: Bool = false) {
        let string = textStorage.string as NSString
        guard string.length > 0 else { return }
        let location = min(editedRange.location, string.length)
        let paragraphs = string.paragraphRange(for: NSRange(location: location, length: min(editedRange.length, string.length - location)))
        string.enumerateSubstrings(in: paragraphs, options: [.byParagraphs, .substringNotRequired]) { _, contents, enclosing, _ in
            guard enclosing.length > 0 else { return }
            let rightToLeft = paragraphIsRightToLeft(textStorage, contents: contents, styleLocation: enclosing.location)
            let target: NSTextAlignment = rightToLeft || interfaceRightToLeft ? .right : .natural
            textStorage.enumerateAttribute(.paragraphStyle, in: enclosing, options: []) { value, range, _ in
                let style = value as? NSParagraphStyle ?? NSParagraphStyle.default
                guard style.alignment != target else { return }
                let updated = (style.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
                updated.alignment = target
                textStorage.addAttribute(.paragraphStyle, value: updated, range: range)
            }
        }
    }
}

extension LoomTextKitEditor {
    func alignParagraphs(around editedRange: NSRange) {
        guard alignsParagraphsByWritingDirection else { return }
        mutateStorage {
            LoomWritingDirection.alignParagraphs(textStorage, around: editedRange, interfaceRightToLeft: interfaceRightToLeft)
        }
    }

    func applyInterfaceAlignment() {
        guard alignsParagraphsByWritingDirection else { return }
        let target: NSTextAlignment = interfaceRightToLeft ? .right : .natural
        typingAttributes = Self.aligned(typingAttributes, target)
        defaultAttributes = Self.aligned(defaultAttributes, target)
        alignParagraphs(around: NSRange(location: 0, length: textStorage.length))
        refresh()
    }

    static func aligned(_ attributes: [NSAttributedString.Key: Any], _ alignment: NSTextAlignment) -> [NSAttributedString.Key: Any] {
        var result = attributes
        let style = ((attributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        style.alignment = alignment
        result[.paragraphStyle] = style
        return result
    }

    func emptyLineCaretX(_ attributes: [NSAttributedString.Key: Any]) -> CGFloat {
        let paragraph = attributes[.paragraphStyle] as? NSParagraphStyle
        let padding = textContainer.lineFragmentPadding
        let width = textContainer.size.width
        let rightToLeft = paragraph?.baseWritingDirection == .rightToLeft
        switch paragraph?.alignment ?? .natural {
        case .right: return max(padding, width - padding - caretWidth)
        case .center: return max(padding, (width - caretWidth) / 2)
        case .natural where rightToLeft, .justified where rightToLeft: return max(padding, width - padding - caretWidth)
        default: return (paragraph?.firstLineHeadIndent ?? 0) + padding
        }
    }
}
