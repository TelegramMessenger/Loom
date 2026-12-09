import LoomPlatform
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

extension TextBox {
    func revealPaths(_ counts: [Int], origin: CGPoint, bounds: CGRect) -> [CGPath] {
        var bands: [(range: NSRange, rect: CGRect)] = []
        var top: CGFloat = 0
        return counts.map { count in
            let path = CGMutablePath()
            guard count > 0 else { return path }
            for i in lines.indices {
                if i == bands.count {
                    var descent: CGFloat = 0, leading: CGFloat = 0
                    CTLineGetTypographicBounds(lines[i], nil, &descent, &leading)
                    let bottom = i == lines.count - 1 ? max(bounds.height, top) : origin.y + origins[i].y + descent + max(2, leading)
                    let rect = CGRect(x: 0, y: top, width: bounds.width, height: max(0, bottom - top))
                    bands.append((lineRange(i), rect))
                    top = bottom
                }
                let (range, rect) = bands[i]
                if count >= NSMaxRange(range) {
                    path.addRect(rect)
                } else {
                    if count > range.location {
                        let width = origin.x + origins[i].x + CTLineGetOffsetForStringIndex(lines[i], count, nil)
                        path.addRect(CGRect(x: rect.origin.x, y: rect.origin.y, width: max(0, width), height: rect.height))
                    }
                    break
                }
            }
            return path
        }
    }
}
