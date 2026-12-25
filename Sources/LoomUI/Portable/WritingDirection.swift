import Foundation
import LoomCore

public enum LoomWritingDirection {
    private static let isolateInitiators = CharacterSet(charactersIn: "\u{2066}\u{2067}\u{2068}")
    private static let strongRightToLeftCharacter = "\u{05D0}"
    private static let initialPrefixLength = 64
    private static let directionMarks: Set<UInt32> = [0x200F, 0x202B, 0x202E, 0x2067]

    public static func resolvesRightToLeft(_ paragraph: String) -> Bool {
        var text = paragraph
        text.makeContiguousUTF8()
        guard text.unicodeScalars.contains(where: { LoomBidiLine.isRightToLeft($0) || directionMarks.contains($0.value) }) else { return false }
        return resolvesRightToLeft(paragraph) { prefix in
            let probe = NSAttributedString(string: prefix + " "), space = probe.length - 1
            return LoomTypesetter.line(probe).directionRuns.first { NSLocationInRange(space, $0.range) }?.isRightToLeft ?? false
        }
    }

    static func isRightToLeft(_ paragraph: String, style: TextEditorParagraphStyle) -> Bool {
        style.baseIsRightToLeft ?? resolvesRightToLeft(paragraph)
    }

    static func paragraphIsRightToLeft(_ text: NSAttributedString, at index: Int) -> Bool? {
        paragraphContents(text.string as NSString, at: index).map { contents in
            let style = contents.location < text.length ? text.attribute(.paragraphStyle, at: contents.location, effectiveRange: nil) : nil
            return isRightToLeft((text.string as NSString).substring(with: contents), style: TextEditorParagraphStyle(style))
        }
    }

    static func paragraphAlignmentChanges(in text: NSAttributedString, paragraph: NSRange, rightToLeft: Bool) -> [(range: NSRange, value: Any)] {
        var changes: [(range: NSRange, value: Any)] = []
        text.enumerateAttribute(.paragraphStyle, in: paragraph, options: []) { value, range, _ in
            let style = TextEditorParagraphStyle(value)
            guard style.isJustified || style.alignment != (rightToLeft ? .right : nil) else { return }
            changes.append((range, TextEditorParagraphStyle.aligned(value, toRight: rightToLeft)))
        }
        return changes
    }

    static func resolvesRightToLeft(_ paragraph: String, trailingSpaceIsRightToLeft: (String) -> Bool) -> Bool {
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

    static func paragraphContents(_ text: NSString, at index: Int) -> NSRange? {
        guard index >= 0, index <= text.length, text.length > 0 else { return nil }
        var start = 0, end = 0, contentsEnd = 0
        text.getParagraphStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: index, length: 0))
        return end > start ? NSRange(location: start, length: contentsEnd - start) : nil
    }

    static func edge(of selection: NSRange, right: Bool, rightToLeft: Bool) -> Int {
        right != rightToLeft ? NSMaxRange(selection) : selection.location
    }
}

struct LoomEmptyLine {
    enum Edge { case left, right, center }

    var edge: Edge
    var indent: CGFloat
    var padding: CGFloat
    var width: CGFloat

    func caretX(caretWidth: CGFloat) -> CGFloat {
        switch edge {
        case .left: return indent + padding
        case .right: return max(padding, width - padding - caretWidth)
        case .center: return max(padding, (width - caretWidth) / 2)
        }
    }
}
