import AppKit
import CoreText

final class LoomRevealMask: CAShapeLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }

    static func discrete(_ a: CAAnimation) -> CAAnimation {
        if let k = a as? CAKeyframeAnimation {
            k.calculationMode = .discrete
            k.timingFunctions = nil
            k.keyTimes = nil
        } else if let group = a as? CAAnimationGroup {
            group.animations?.forEach { _ = discrete($0) }
        }
        return a
    }
}

extension TextBox: RevealTextBackend {
    var revealLineCount: Int { lines.count }
    func revealLine(_ i: Int) -> RevealTextLine {
        var descent: CGFloat = 0, leading: CGFloat = 0
        CTLineGetTypographicBounds(lines[i], nil, &descent, &leading)
        return RevealTextLine(range: lineRange(i), origin: origins[i], descent: descent, leading: leading)
    }

    func revealWidth(_ i: Int, shown: NSRange) -> (x: CGFloat, width: RevealTextWidth) {
        if TextSystem.attributedLineContainsRightToLeftRuns(lines[i]) {
            return (origins[i].x, .spans(runSpans(shown, in: lines[i], runs: CTLineGetGlyphRuns(lines[i]) as! [CTRun])))
        }
        return (origins[i].x, .advance(CTLineGetOffsetForStringIndex(lines[i], NSMaxRange(shown), nil)))
    }

    func makeRevealPath() -> CGMutablePath { CGMutablePath() }
    func copyRevealPath(_ path: CGMutablePath) -> CGMutablePath? { path.mutableCopy() }
    func addRevealRect(_ rect: CGRect, to path: CGMutablePath) { path.addRect(rect) }

    func revealPaths(_ counts: [Int], origin: CGPoint, bounds: CGRect) -> [CGPath] {
        revealMasks(counts, origin: origin, bounds: bounds)
    }
}
