import CoreGraphics
import LoomCore

final class LoomTextFills {
    static let trackedLimit = 128
    private var painted: [CGRect]?

    init(onEmptyCanvas: Bool = false) {
        painted = onEmptyCanvas ? [] : nil
    }

    func roundedRect(_ rect: CGRect, radius: CGFloat, in ctx: CGContext) {
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        guard let solid = takeEmpty(rect) ? LoomFillGeometry.solidParts(of: rect, radius: radius, under: ctx.ctm) : nil else {
            ctx.addPath(path)
            ctx.fillPath()
            return
        }
        ctx.setBlendMode(.copy)
        ctx.fill(solid)
        ctx.setBlendMode(.normal)
        ctx.addPath(path)
        ctx.addRects(solid)
        ctx.fillPath(using: .evenOdd)
    }

    func note(_ rect: CGRect) {
        _ = takeEmpty(rect)
    }

    private func takeEmpty(_ rect: CGRect) -> Bool {
        guard let known = painted, known.count < Self.trackedLimit else {
            painted = nil
            return false
        }
        painted?.append(rect)
        return !known.contains { $0.intersects(rect) }
    }
}
