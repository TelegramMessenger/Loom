import Foundation
import LoomCore

struct LoomRaisedPlacement {
    let origin: CGPoint
    let clip: CGRect
    let visible: CGRect
    let cornerRadius: CGFloat
    let clipped: Bool
    let maskFrame: CGRect?

    var bounds: CGRect { LoomRaisedPlacement.relative(clip, to: origin) }

    init(of element: Element, at origin: CGPoint, area: CGRect, limit: CGRect?, inScroll: Bool, until scroll: Element? = nil,
         frame: (Element) -> CGRect?) {
        var clip = area
        var radius: CGFloat = 0
        var viewport: CGRect?
        var clipped = false
        var ancestor = element.parent
        while let parent = ancestor, parent !== scroll {
            if !clipped, parent.style.clip, let rect = frame(parent) {
                clip = limit.map { rect.intersection($0) } ?? rect
                radius = min(parent.style.cornerRadius, min(clip.width, clip.height) / 2)
                clipped = true
                if inScroll { break }
            } else if !inScroll, parent.kind == .hscroll || parent.kind == .hlist, !parent.style.pager, let rect = frame(parent) {
                viewport = viewport.map { $0.intersection(rect) } ?? rect
            }
            ancestor = parent.parent
        }
        if clip.isNull { clip = .zero }
        let shown = viewport.map { clip.intersection($0) } ?? clip
        let visible = shown.isNull ? .zero : shown
        let cut = viewport.map { !$0.contains(clip) } ?? false
        self.origin = origin
        self.clip = clip
        self.visible = visible
        self.clipped = clipped
        cornerRadius = radius
        maskFrame = cut ? LoomRaisedPlacement.relative(visible, to: origin) : nil
    }

    private static func relative(_ rect: CGRect, to origin: CGPoint) -> CGRect {
        CGRect(x: rect.minX - origin.x, y: rect.minY - origin.y, width: rect.width, height: rect.height)
    }
}
