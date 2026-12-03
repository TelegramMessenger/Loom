#if os(macOS)
import LoomPlatform

extension LoomLayerScrollMotion {
    static var optionKeyDown: Bool { NSEvent.modifierFlags.contains(.option) }
}
#endif
