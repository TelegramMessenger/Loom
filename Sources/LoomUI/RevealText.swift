import LoomPlatform
#if canImport(CoreText)
import CoreText
#endif

final class LoomRevealMask: LoomCAShapeLayer {
    override func action(forKey event: String) -> LoomCAAction? { NSNull() }

    static func discrete(_ a: LoomCAAnimation) -> LoomCAAnimation {
        if let k = a as? LoomCAKeyframeAnimation {
            k.calculationMode = .discrete
            k.timingFunctions = nil
            k.keyTimes = nil
        } else if let group = a as? LoomCAAnimationGroup {
            group.animations?.forEach { _ = discrete($0) }
        }
        return a
    }
}

extension TextBox {
    func revealPaths(_ counts: [Int], origin: CGPoint, bounds: CGRect) -> [LoomCGPath] {
        let lines = textLines
        var bands: [(range: NSRange, rect: CGRect)] = []
        var top: CGFloat = 0
        return counts.map { count in
            let path = LoomCGMutablePath()
            guard count > 0 else { return path }
            for i in lines.indices {
                if i == bands.count {
                    let m = lines[i].metrics
                    let bottom = i == lines.count - 1 ? max(bounds.height, top) : origin.y + origins[i].y + m.descent + max(2, m.leading)
                    let rect = CGRect(x: 0, y: top, width: bounds.width, height: max(0, bottom - top))
                    bands.append((lineRange(i), rect))
                    top = bottom
                }
                let (range, rect) = bands[i]
                if count >= NSMaxRange(range) {
                    path.addRect(rect)
                } else {
                    if count > range.location {
                        let width = origin.x + origins[i].x + lines[i].offset(at: count)
                        path.addRect(CGRect(x: rect.origin.x, y: rect.origin.y, width: max(0, width), height: rect.height))
                    }
                    break
                }
            }
            return path
        }
    }
}
