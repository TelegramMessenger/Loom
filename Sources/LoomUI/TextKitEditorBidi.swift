import AppKit
import LoomCore

extension LoomTextKitEditor {
    struct BidiLine {
        let range: NSRange
        let full: NSRange
        let line: LoomShapedLine
        let origin: CGFloat
        let rightToLeftBase: Bool

        func visualX(_ index: Int) -> CGFloat {
            origin + line.caret(at: index - range.location).primary
        }

        func neighbor(of head: Int, right: Bool, text: NSString) -> Int? {
            let current = visualX(head)
            var best: (index: Int, x: CGFloat)?
            var boundary = range.location
            while true {
                if boundary != head {
                    let x = visualX(boundary)
                    let beyond = right ? x > current + 0.5 : x < current - 0.5
                    if beyond, best.map({ right ? x < $0.x : x > $0.x }) ?? true { best = (boundary, x) }
                }
                if boundary >= NSMaxRange(range) { break }
                boundary = NSMaxRange(text.rangeOfComposedCharacterSequence(at: boundary))
            }
            return best?.index
        }
    }

    static func isRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: return true
        default: return false
        }
    }

    func isRightToLeftParagraph(at index: Int) -> Bool {
        LoomWritingDirection.paragraphIsRightToLeft(textStorage, at: min(index, textStorage.length)) ?? false
    }

    func bidiIndex(at point: CGPoint, character: Int) -> Int? {
        guard let line = bidiLine(at: character, upstream: false) else { return nil }
        let text = textStorage.string as NSString
        let rightToLeftRuns = line.line.directionRuns.filter(\.isRightToLeft).map {
            NSRange(location: line.range.location + $0.range.location, length: $0.range.length)
        }
        let used = layoutManager.lineFragmentUsedRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: line.range.location), effectiveRange: nil)
        if point.x >= used.maxX { return line.rightToLeftBase ? line.range.location : NSMaxRange(line.range) }
        if point.x < used.minX { return line.rightToLeftBase ? NSMaxRange(line.range) : line.range.location }
        var nearest: (distance: CGFloat, index: Int)?
        var location = line.range.location
        while location < NSMaxRange(line.range) {
            let composed = text.rangeOfComposedCharacterSequence(at: location)
            let glyphs = layoutManager.glyphRange(forCharacterRange: composed, actualCharacterRange: nil)
            location = NSMaxRange(composed)
            guard glyphs.length > 0 else { continue }
            let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
            let rightToLeft = rightToLeftRuns.contains { NSLocationInRange(composed.location, $0) }
            let leftEdge = rightToLeft ? NSMaxRange(composed) : composed.location
            let rightEdge = rightToLeft ? composed.location : NSMaxRange(composed)
            if point.x >= rect.minX, point.x < rect.maxX { return point.x < rect.midX ? leftEdge : rightEdge }
            for (x, index) in [(rect.minX, leftEdge), (rect.maxX, rightEdge)] where nearest.map({ abs(point.x - x) < $0.distance }) ?? true {
                nearest = (abs(point.x - x), index)
            }
        }
        return nearest?.index
    }

    func bidiLine(at index: Int, upstream: Bool) -> BidiLine? {
        let text = textStorage.string as NSString
        guard text.length > 0 else { return nil }
        let full = lineRange(at: index, upstream: upstream)
        var range = full
        if range.length > 0, text.character(at: NSMaxRange(range) - 1) == 10 { range.length -= 1 }
        return Self.bidiLine(textStorage, range: range, full: full) {
            let glyph = layoutManager.glyphIndexForCharacter(at: range.location)
            return layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).minX
        }
    }

    static func bidiLine(_ textStorage: NSTextStorage, range: NSRange, full: NSRange, origin: () -> CGFloat = { 0 }) -> BidiLine? {
        guard range.length > 0, (textStorage.string as NSString).substring(with: range).unicodeScalars.contains(where: isRightToLeft) else { return nil }
        let rightToLeft = LoomWritingDirection.paragraphIsRightToLeft(textStorage, at: range.location) ?? false
        let content = NSMutableAttributedString(attributedString: textStorage.attributedSubstring(from: range))
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = rightToLeft ? .rightToLeft : .leftToRight
        content.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: content.length))
        let line = LoomTypesetter.line(content)
        return BidiLine(range: range, full: full, line: line, origin: origin(), rightToLeftBase: rightToLeft)
    }

    func bidiCaretX(at index: Int) -> CGFloat? {
        guard let line = bidiLine(at: index, upstream: false), index >= line.range.location, index <= NSMaxRange(line.range) else { return nil }
        return line.visualX(index)
    }

    func visualTarget(right: Bool, extending: Bool) -> Int {
        let range = selection
        let rightToLeft = isRightToLeftParagraph(at: head)
        if !extending, range.length > 0 { return right != rightToLeft ? NSMaxRange(range) : range.location }
        guard let line = bidiLine(at: head, upstream: isUpstream(at: head)), head >= line.range.location, head <= NSMaxRange(line.range) else {
            return horizontalTarget(forward: right != rightToLeft, extending: true)
        }
        let text = textStorage.string as NSString
        if let target = line.neighbor(of: head, right: right, text: text) { return target }
        if right != line.rightToLeftBase { return min(NSMaxRange(line.full), text.length) }
        guard line.full.location > 0 else { return 0 }
        if text.character(at: line.full.location - 1) == 10 { return line.full.location - 1 }
        pendingUpstream = true
        return line.full.location
    }
}
