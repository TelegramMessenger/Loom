#if os(iOS)
import LoomPlatform

extension LoomLayerScrollMotion {
    var dragsScroller: Bool { knobDrag != nil }
}
#endif
