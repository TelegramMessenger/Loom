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

    static func withEffectLayer<T>(_ key: LoomMaterialKey, _ body: (CALayer) -> T?) -> T? {
        guard let material = NSVisualEffectView.Material(rawValue: key.material) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance.loom(dark: key.dark)
        let view = NSVisualEffectView(frame: rect)
        view.wantsLayer = true
        view.material = material
        view.blendingMode = .withinWindow
        view.state = key.inactive ? .inactive : .active
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        defer { window.contentView = nil }
        guard let layer = view.layer else { return nil }
        return body(layer)
    }

    static func template(_ key: LoomMaterialKey, in layer: CALayer) -> CALayer? {
        if key.inactive {
            guard let group = layer.sublayers?.first, let flat = group.sublayers?.filter({ type(of: $0) == CALayer.self }), !flat.isEmpty else { return nil }
            group.removeFromSuperlayer()
            group.autoresizingMask = []
            group.sublayers = flat
            for s in flat { s.autoresizingMask = [] }
            return group
        }
        guard let backdrop = find(layer) else { return nil }
        if isFull(key.material), let group = backdrop.superlayer {
            group.removeFromSuperlayer()
            group.autoresizingMask = []
            for s in group.sublayers ?? [] { s.autoresizingMask = [] }
            return group
        }
        backdrop.autoresizingMask = []
        return reduced(backdrop)
    }

    private static func find(_ l: CALayer?) -> CALayer? {
        guard let l = l else { return nil }
        if NSStringFromClass(type(of: l)) == "CABackdropLayer" { return l }
        for s in l.sublayers ?? [] { if let f = find(s) { return f } }
        return nil
    }
}

extension LoomView {
    func syncWindowMaterials() {
        renderer.setWindowInactive(window.map { !($0.isKeyWindow || ($0.isMainWindow && NSApplication.shared.isActive) || !$0.canBecomeKey) } ?? false)
    }
}
#endif
