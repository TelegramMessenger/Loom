#if os(iOS)
import LoomPlatform

extension LoomLayerScrollMotion {
    var optionKeyDown: Bool { view?.pointerModifiers.contains(.option) == true }
}
#endif
