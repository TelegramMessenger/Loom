import CoreGraphics

final class LoomTextFills {
    static let trackedLimit = 128
    private var painted: [CGRect]?

    init(onEmptyCanvas: Bool = false) {
        painted = onEmptyCanvas ? [] : nil
    }

    func roundedRect(_ rect: CGRect, radius: CGFloat, in ctx: CGContext) {
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        guard let solid = takeEmpty(rect) ? Self.solidParts(of: rect, radius: radius, under: ctx.ctm) : nil else {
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

    static func solidParts(of rect: CGRect, radius: CGFloat, under ctm: CGAffineTransform) -> [CGRect]? {
        guard ctm.b == 0, ctm.c == 0, ctm.a != 0, ctm.d != 0 else { return nil }
        let device = rect.applying(ctm)
        let outer = pixels(device, inset: .zero)
        let inner = pixels(device, inset: CGSize(width: radius * abs(ctm.a), height: radius * abs(ctm.d)))
        guard inner.width > 0, outer.height > 0 else { return nil }
        let parts: [CGRect]
        if inner.height > 0 {
            parts = [
                CGRect(x: outer.minX, y: inner.minY, width: outer.width, height: inner.height),
                CGRect(x: inner.minX, y: outer.minY, width: inner.width, height: inner.minY - outer.minY),
                CGRect(x: inner.minX, y: inner.maxY, width: inner.width, height: outer.maxY - inner.maxY),
            ]
        } else {
            parts = [CGRect(x: inner.minX, y: outer.minY, width: inner.width, height: outer.height)]
        }
        let back = ctm.inverted()
        return parts.filter { !$0.isEmpty }.map { $0.applying(back) }
    }

    private static func pixels(_ rect: CGRect, inset: CGSize) -> (minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat, width: CGFloat, height: CGFloat) {
        let minX = (rect.minX + inset.width).rounded(.up), maxX = (rect.maxX - inset.width).rounded(.down)
        let minY = (rect.minY + inset.height).rounded(.up), maxY = (rect.maxY - inset.height).rounded(.down)
        return (minX, minY, maxX, maxY, maxX - minX, maxY - minY)
    }
}
