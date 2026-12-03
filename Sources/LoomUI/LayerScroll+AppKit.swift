#if os(macOS)
import LoomPlatform

extension LoomLayerScrollMotion {
    var optionKeyDown: Bool { NSEvent.modifierFlags.contains(.option) }
}
#endif
