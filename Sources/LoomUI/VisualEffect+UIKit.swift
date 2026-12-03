#if os(iOS)
import LoomPlatform

extension LoomMaterialTemplates {
    static let appearanceBasedRaw = UIBlurEffect.Style.systemMaterial.rawValue
    static let lightRaw = UIBlurEffect.Style.light.rawValue
    static let darkRaw = UIBlurEffect.Style.dark.rawValue
    static let ultraDarkRaw = UIBlurEffect.Style.systemThickMaterialDark.rawValue
    static let menuRaw = UIBlurEffect.Style.systemThickMaterial.rawValue

    static func material(_ name: String) -> UIBlurEffect.Style? {
        switch name {
        case "window": return UIBlurEffect.Style(rawValue: appearanceBasedRaw)
        case "light": return UIBlurEffect.Style(rawValue: lightRaw)
        case "ultraDark": return UIBlurEffect.Style(rawValue: ultraDarkRaw)
        case "dark": return UIBlurEffect.Style(rawValue: darkRaw)
        case "hudWindow": return .systemThinMaterial
        case "titlebar": return .systemChromeMaterial
        case "menu": return UIBlurEffect.Style(rawValue: menuRaw)
        default: return nil
        }
    }

    static func withEffectLayer<T>(_ key: LoomMaterialKey, _ body: (CALayer) -> T?) -> T? {
        guard let style = UIBlurEffect.Style(rawValue: key.material) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        let window = UIWindow(frame: rect)
        window.overrideUserInterfaceStyle = key.dark ? .dark : .light
        let view = UIVisualEffectView(effect: UIBlurEffect(style: style))
        view.frame = rect
        window.addSubview(view)
        view.layoutIfNeeded()
        defer { view.removeFromSuperview() }
        return body(view.layer)
    }

    static func template(_ key: LoomMaterialKey, in layer: CALayer) -> CALayer? {
        guard let backdrop = find(layer) else { return nil }
        if isFull(key.material), let group = backdrop.superlayer {
            group.removeFromSuperlayer()
            return group
        }
        return reduced(backdrop)
    }

    private static func find(_ l: CALayer) -> CALayer? {
        if NSStringFromClass(type(of: l)).hasSuffix("CABackdropLayer") { return l }
        for s in l.sublayers ?? [] { if let f = find(s) { return f } }
        return nil
    }
}
#endif
