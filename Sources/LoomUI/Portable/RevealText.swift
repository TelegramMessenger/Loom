import Foundation
import LoomCore

struct RevealTextLine {
    let range: NSRange
    let origin: CGPoint
    let descent: CGFloat
    let leading: CGFloat
}

enum RevealTextWidth: Equatable {
    case advance(CGFloat)
    case spans([ClosedRange<CGFloat>])
}

extension LoomLineGeometry {
    func revealLine(origin: CGPoint) -> RevealTextLine {
        let metrics = self.metrics
        return RevealTextLine(range: characterRange, origin: origin, descent: metrics.descent, leading: metrics.leading)
    }

    func revealWidth(shown: NSRange, skipsTokens: Bool) -> RevealTextWidth {
        if containsRightToLeft {
            return .spans(runSpans(shown, skipsTokens: skipsTokens))
        }
        return .advance(caret(at: NSMaxRange(shown)).primary)
    }
}

protocol RevealTextBackend {
    associatedtype RevealPath: AnyObject
    var revealLineCount: Int { get }
    func revealLine(_ i: Int) -> RevealTextLine
    func revealWidth(_ i: Int, shown: NSRange) -> (x: CGFloat, width: RevealTextWidth)
    func makeRevealPath() -> RevealPath
    func copyRevealPath(_ path: RevealPath) -> RevealPath?
    func addRevealRect(_ rect: CGRect, to path: RevealPath)
}

extension RevealTextBackend {
    func revealMasks(_ counts: [Int], origin: CGPoint, bounds: CGRect) -> [RevealPath] {
        let lineCount = revealLineCount
        var bands: [(range: NSRange, rect: CGRect)] = []
        var top: CGFloat = 0
        let prefix = lineCount > 1 ? makeRevealPath() : nil
        var completed = 0
        var prefixEnd = 0
        func path(for count: Int) -> RevealPath {
            guard count > 0 else { return makeRevealPath() }
            let copy = completed > 0 && count >= prefixEnd ? prefix.flatMap(copyRevealPath) : nil
            let path = copy ?? makeRevealPath()
            let start = copy == nil ? 0 : completed
            for i in start..<lineCount {
                if i == bands.count {
                    let line = revealLine(i)
                    let bottom = i == lineCount - 1 ? max(bounds.height, top) : origin.y + line.origin.y + line.descent + max(2, line.leading)
                    bands.append((line.range, CGRect(x: 0, y: top, width: bounds.width, height: max(0, bottom - top))))
                    top = bottom
                }
                let (range, rect) = bands[i]
                if count >= NSMaxRange(range) {
                    addRevealRect(rect, to: path)
                    if i == completed, let prefix {
                        addRevealRect(rect, to: prefix)
                        prefixEnd = max(prefixEnd, NSMaxRange(range))
                        completed += 1
                    }
                } else {
                    if count > range.location {
                        let partial = revealWidth(i, shown: NSRange(location: range.location, length: count - range.location))
                        let x = origin.x + partial.x
                        switch partial.width {
                        case let .advance(width):
                            addRevealRect(CGRect(x: rect.origin.x, y: rect.origin.y, width: max(0, x + width), height: rect.height), to: path)
                        case let .spans(spans):
                            for span in spans {
                                addRevealRect(CGRect(x: x + span.lowerBound, y: rect.origin.y, width: span.upperBound - span.lowerBound, height: rect.height), to: path)
                            }
                        }
                    }
                    break
                }
            }
            return path
        }
        if let first = counts.first, let last = counts.last, first > last {
            return counts.reversed().map(path).reversed()
        }
        return counts.map(path)
    }
}
