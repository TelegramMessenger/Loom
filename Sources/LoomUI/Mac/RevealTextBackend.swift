import AppKit
import LoomCore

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
        lines[i].revealLine(origin: origins[i])
    }

    func revealWidth(_ i: Int, shown: NSRange) -> (x: CGFloat, width: RevealTextWidth) {
        (origins[i].x, lines[i].revealWidth(shown: shown, skipsTokens: truncationSource != nil))
    }

    func makeRevealPath() -> CGMutablePath { CGMutablePath() }
    func copyRevealPath(_ path: CGMutablePath) -> CGMutablePath? { path.mutableCopy() }
    func addRevealRect(_ rect: CGRect, to path: CGMutablePath) { path.addRect(rect) }

    func revealPaths(_ counts: [Int], origin: CGPoint, bounds: CGRect) -> [CGPath] {
        revealMasks(counts, origin: origin, bounds: bounds)
    }
}
