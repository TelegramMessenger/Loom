import AppKit
import CoreText

enum LoomTextTruncation {
    case start
    case middle
    case end

    init(code: Int) {
        self = code == 1 ? .middle : (code == 2 ? .start : .end)
    }

    var ct: CTLineTruncationType {
        switch self {
        case .start: return .start
        case .middle: return .middle
        case .end: return .end
        }
    }
}

struct LoomTextShaper {
    let typesetter: CTTypesetter

    init(_ text: NSAttributedString) {
        typesetter = CTTypesetterCreateWithAttributedString(text)
    }

    static func line(_ text: NSAttributedString) -> LoomTextLine {
        LoomTextLine(CTLineCreateWithAttributedString(text))
    }

    func breakCount(from start: Int, width: CGFloat) -> Int {
        CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
    }

    func clusterCount(from start: Int, width: CGFloat) -> Int {
        CTTypesetterSuggestClusterBreak(typesetter, start, Double(width))
    }

    func line(from start: Int, count: Int) -> LoomTextLine {
        LoomTextLine(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
    }

    func line(from start: Int, count: Int, offset: CGFloat) -> LoomTextLine {
        LoomTextLine(CTTypesetterCreateLineWithOffset(typesetter, CFRange(location: start, length: count), Double(offset)))
    }
}

extension LoomTextLine {
    func truncated(to width: CGFloat, _ mode: LoomTextTruncation, token: LoomTextLine) -> LoomTextLine? {
        CTLineCreateTruncatedLine(ct, Double(width), mode.ct, token.ct).map(LoomTextLine.init)
    }

    var containsRightToLeft: Bool {
        (CTLineGetGlyphRuns(ct) as! [CTRun]).contains { CTRunGetStatus($0).contains(.rightToLeft) }
    }

    var firstRunIsRightToLeft: Bool {
        (CTLineGetGlyphRuns(ct) as! [CTRun]).first.map { CTRunGetStatus($0).contains(.rightToLeft) } ?? false
    }

    func penOffset(flush: CGFloat, width: CGFloat) -> CGFloat {
        CGFloat(CTLineGetPenOffsetForFlush(ct, flush, Double(width)))
    }
}
