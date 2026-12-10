#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomMagnifyView {
    public var mouseInContent: Bool {
        guard let window else { return false }
        return contentView.frame.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    func dragContent(to current: CGPoint) {
        let size = magnifiedSize
        if moveStart.x == 0 || moveStart.y == 0 || (frame.width > size.width && frame.height > size.height) { return }
        let moved = clamp(CGPoint(x: moveContentStart.x + current.x - moveStart.x, y: moveContentStart.y + current.y - moveStart.y))
        var point = contentView.frame.origin
        if size.width > frame.width { point.x = moved.x }
        if size.height > frame.height { point.y = moved.y }
        contentView.setFrameOrigin(point)
    }

    func scrollContent(x: CGFloat, y: CGFloat) {
        let start = contentView.frame.origin
        let size = magnifiedSize
        let moved = clamp(CGPoint(x: start.x + x, y: start.y + y))
        var point = start
        if x != 0, size.width > frame.width { point.x = moved.x }
        if y != 0, size.height > frame.height { point.y = moved.y }
        if point != start { contentView.setFrameOrigin(point) }
    }

    func setContentFrame(_ frame: CGRect, animated: Bool) {
        if animated { contentView.animateFrame(to: frame, duration: 0.25) } else { contentView.frame = frame }
    }
}
#endif
