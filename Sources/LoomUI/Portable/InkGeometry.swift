import Foundation
import LoomCore

public struct LoomInkGeometry {
    public let frame: CGRect
    public let topLeading: CGFloat
    public let topTrailing: CGFloat
    public let bottomLeading: CGFloat
    public let bottomTrailing: CGFloat

    init?(of id: String, in root: Element, origin: CGPoint = .zero) {
        let style = root.style
        guard !style.hidden else { return nil }
        let frame = root.frame.offsetBy(dx: origin.x + style.offsetX, dy: origin.y + style.offsetY)
        guard style.id != id else {
            let radius = style.cornerRadius
            let corners = LoomCornerGeometry(style.corners, fallback: radius)
            let limit = max(0, min(frame.width, frame.height) / 2)
            self.frame = frame
            topLeading = min(limit, corners?.topLeading ?? radius)
            topTrailing = min(limit, corners?.topTrailing ?? radius)
            bottomLeading = min(limit, corners?.bottomLeading ?? radius)
            bottomTrailing = min(limit, corners?.bottomTrailing ?? radius)
            return
        }
        for child in root.children {
            if let result = LoomInkGeometry(of: id, in: child, origin: root.kind.isTransparent ? origin : frame.origin) {
                self = result
                return
            }
        }
        return nil
    }
}
