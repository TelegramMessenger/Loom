#if canImport(CoreText) || os(Windows)
import Foundation
import LoomCore
import LoomGeometry

package enum LoomTextPlacement {
    package static let outset = CGSize(width: 2, height: 3)

    package static func origin(_ box: TextBox, bounds: CGRect, inset: Insets, align: Align) -> CGPoint {
        let content = CGRect(x: inset.leading, y: inset.top, width: bounds.width - inset.horizontal, height: bounds.height - inset.vertical)
        let dx: CGFloat
        switch align {
        case .center: dx = box.key.smooth && box.key.host == nil ? (content.width - box.size.width) / 2 : ((content.width - box.size.width) / 2).rounded()
        case .end: dx = content.width - box.size.width
        default: dx = 0
        }
        let dy = max(0, ((content.height - box.size.height) / 2).rounded())
        return CGPoint(x: content.minX + max(0, dx), y: content.minY + dy)
    }

    package static func liveFrame(_ box: TextBox, bounds: CGRect, inset: Insets, align: Align, ink: CGRect?) -> (frame: CGRect, at: CGPoint) {
        let full = bounds.insetBy(dx: -outset.width, dy: -outset.height)
        let at = origin(box, bounds: bounds, inset: inset, align: align)
        var r = CGRect(origin: at, size: box.size)
        if let ink, !ink.isEmpty { r = r.union(ink.offsetBy(dx: at.x, dy: at.y)) }
        r = r.insetBy(dx: -outset.width, dy: -outset.height)
        let minX = r.minX.rounded(.down), minY = r.minY.rounded(.down)
        let snapped = CGRect(x: minX, y: minY, width: r.maxX.rounded(.up) - minX, height: r.maxY.rounded(.up) - minY).intersection(full)
        return (snapped.isNull || snapped.isEmpty ? full : snapped, at)
    }

    package static func draw(_ box: TextBox, in ctx: LoomCGContext, bounds: CGRect, color: LoomCGColor, inset: Insets, align: Align, backingScale: CGFloat = 1, selection: (range: NSRange, color: LoomCGColor)? = nil, spoiler: TextBox.SpoilerMode = .hidden) {
        let o = origin(box, bounds: bounds, inset: inset, align: align)
        ctx.saveGState()
        ctx.translateBy(x: bounds.minX + o.x, y: bounds.minY + o.y)
        box.draw(in: ctx, color: color, backingScale: backingScale, selection: selection, spoiler: spoiler)
        ctx.restoreGState()
    }
}
#endif
