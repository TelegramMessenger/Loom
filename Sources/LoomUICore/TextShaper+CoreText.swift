#if canImport(CoreText)
import LoomPlatform
import CoreText

extension LoomTextTruncation {
    package var ct: CTLineTruncationType {
        switch self {
        case .start: return .start
        case .middle: return .middle
        case .end: return .end
        }
    }
}

package struct LoomTextShaper {
    package let typesetter: CTTypesetter

    package init(_ text: NSAttributedString) {
        typesetter = CTTypesetterCreateWithAttributedString(text)
    }

    package static func line(_ text: NSAttributedString) -> LoomTextLine {
        LoomTextLine(CTLineCreateWithAttributedString(text))
    }

    package func breakCount(from start: Int, width: CGFloat) -> Int {
        CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
    }

    package func clusterCount(from start: Int, width: CGFloat) -> Int {
        CTTypesetterSuggestClusterBreak(typesetter, start, Double(width))
    }

    package func line(from start: Int, count: Int) -> LoomTextLine {
        LoomTextLine(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
    }

    package func line(from start: Int, count: Int, offset: CGFloat) -> LoomTextLine {
        LoomTextLine(CTTypesetterCreateLineWithOffset(typesetter, CFRange(location: start, length: count), Double(offset)))
    }
}

extension LoomTextLine {
    package func truncated(to width: CGFloat, _ mode: LoomTextTruncation, token: LoomTextLine) -> LoomTextLine? {
        CTLineCreateTruncatedLine(ct, Double(width), mode.ct, token.ct).map(LoomTextLine.init)
    }

    package var containsRightToLeft: Bool {
        (CTLineGetGlyphRuns(ct) as! [CTRun]).contains { CTRunGetStatus($0).contains(.rightToLeft) }
    }

    package var firstRunIsRightToLeft: Bool {
        (CTLineGetGlyphRuns(ct) as! [CTRun]).first.map { CTRunGetStatus($0).contains(.rightToLeft) } ?? false
    }

    package func penOffset(flush: CGFloat, width: CGFloat) -> CGFloat {
        CGFloat(CTLineGetPenOffsetForFlush(ct, flush, Double(width)))
    }
}
#endif
