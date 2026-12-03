#if os(iOS)
import LoomPlatform
import GameController

extension LoomLayerScrollMotion {
    static var optionKeyDown: Bool {
        guard let keys = GCKeyboard.coalesced?.keyboardInput else { return false }
        return keys.button(forKeyCode: .leftAlt)?.isPressed == true || keys.button(forKeyCode: .rightAlt)?.isPressed == true
    }
}
#endif
