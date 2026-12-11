#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry
import LoomUICore

struct LoomMaterialStyle {
    let rawValue: Int
}

extension LoomMaterialTemplates {
    static let appearanceBasedRaw = 0
    static let lightRaw = 1
    static let darkRaw = 2
    static let ultraDarkRaw = 9
    static let menuRaw = 5

    static func material(_ name: String) -> LoomMaterialStyle? {
        switch name {
        case "window": return LoomMaterialStyle(rawValue: appearanceBasedRaw)
        case "light": return LoomMaterialStyle(rawValue: lightRaw)
        case "ultraDark": return LoomMaterialStyle(rawValue: ultraDarkRaw)
        case "dark": return LoomMaterialStyle(rawValue: darkRaw)
        case "hudWindow": return LoomMaterialStyle(rawValue: 13)
        case "titlebar": return LoomMaterialStyle(rawValue: 3)
        case "menu": return LoomMaterialStyle(rawValue: menuRaw)
        default: return nil
        }
    }

    static func acrylicFilter(dark: Bool) -> LoomBackdropFilter {
        LoomBackdropFilter(radius: 30, saturation: dark ? 2.4 : 2.2, behindWindow: true)
    }

    static func acrylicTint(dark: Bool) -> LoomCGColor { LoomTheme.rgb(dark ? 0x2C2C2C : 0xF9F9F9, 0.8) }

    static func data(_ key: LoomMaterialKey) -> Data? { nil }

    static func cloneExact(_ key: LoomMaterialKey) -> LoomCALayer? {
        let layer = LoomMaterialLayer()
        guard key.reduced || key.inactive else {
            layer.backgroundFilters = LoomSurfaceValues.backdropFilters(blur: 30, saturation: key.dark ? 2.4 : 2.2)
            switch key.material {
            case lightRaw: layer.backgroundColor = LoomTheme.rgb(0xF9F9F9, 0.6)
            case darkRaw: layer.backgroundColor = LoomTheme.rgb(0x2C2C2C, 0.6)
            case ultraDarkRaw: layer.backgroundColor = LoomTheme.rgb(0x202020, 0.75)
            case menuRaw: layer.backgroundColor = LoomTheme.rgb(key.dark ? 0x2C2C2C : 0xF9F9F9, 0.8)
            default: break
            }
            return layer
        }
        switch key.material {
        case lightRaw: layer.backgroundColor = LoomTheme.rgb(0xF9F9F9)
        case darkRaw: layer.backgroundColor = LoomTheme.rgb(0x2C2C2C)
        case ultraDarkRaw: layer.backgroundColor = LoomTheme.rgb(0x202020)
        default: layer.backgroundColor = LoomTheme.rgb(key.dark ? 0x2C2C2C : 0xF9F9F9)
        }
        layer.isOpaque = true
        return layer
    }
}

extension LoomView {
    func syncWindowMaterials() {
        renderer.setWindowInactive(window.map { !$0.isKeyWindow && $0.canBecomeKey } ?? false)
    }
}
#endif
