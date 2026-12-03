#if os(iOS)
import LoomPlatform

extension LoomViewPlugin {
    public func mouseCancelled(_ view: LoomView, at point: CGPoint) -> Bool { mouseUp(view, at: point) }
}
#endif
