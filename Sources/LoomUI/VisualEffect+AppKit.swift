#if os(macOS)
import LoomPlatform

extension LoomMaterialTemplates {
    static let appearanceBasedRaw = 0
    static let lightRaw = 1
    static let darkRaw = 2
    static let ultraDarkRaw = 9
    static let menuRaw = NSVisualEffectView.Material.menu.rawValue

    static func material(_ name: String) -> NSVisualEffectView.Material? {
        switch name {
        case "window": return NSVisualEffectView.Material(rawValue: appearanceBasedRaw)
        case "light": return NSVisualEffectView.Material(rawValue: lightRaw)
        case "ultraDark": return NSVisualEffectView.Material(rawValue: ultraDarkRaw)
        case "dark": return NSVisualEffectView.Material(rawValue: darkRaw)
        case "hudWindow":
            if #available(macOS 10.14, *) { return .hudWindow }
            return nil
        case "titlebar": return .titlebar
        case "menu": return .menu
        default: return nil
        }
    }
}

extension LoomView {
    func syncWindowMaterials() {
        renderer.setWindowInactive(window.map { !($0.isKeyWindow || ($0.isMainWindow && NSApplication.shared.isActive) || !$0.canBecomeKey) } ?? false)
    }
}
#endif
