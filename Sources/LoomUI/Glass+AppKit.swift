#if os(macOS)
import LoomPlatform

extension LoomGlassTemplates {
    static let side: CGFloat = 64

    static func data(_ key: LoomGlassKey) -> Data? {
        if let d = cache[key] { return d }
        guard available, let cls = NSClassFromString("NSGlassEffectView") as? NSView.Type else { return nil }
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        let origin = (NSApp?.keyWindow?.screen ?? NSScreen.main)?.frame.origin ?? .zero
        let window = NSWindow(contentRect: rect.offsetBy(dx: origin.x, dy: origin.y), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        let glass = cls.init(frame: rect)
        glass.setValue(side / 2, forKey: "cornerRadius")
        if #available(macOS 10.14, *) {
            glass.appearance = NSAppearance(named: key.dark ? .darkAqua : .aqua)
        }
        let adaptive = Selector(("set_adaptiveAppearance:"))
        if glass.responds(to: adaptive) {
            typealias Setter = @convention(c) (NSObject, Selector, Int) -> Void
            unsafeBitCast(glass.method(for: adaptive), to: Setter.self)(glass, adaptive, key.dark ? 2 : 1)
        }
        if key.tint.count == 4 {
            glass.setValue(LoomColor(srgbRed: key.tint[0], green: key.tint[1], blue: key.tint[2], alpha: key.tint[3]), forKey: "tintColor")
        }
        window.contentView = glass
        glass.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        defer { window.contentView = nil }
        guard let layer = glass.layer, let sdf = find(layer), let parts = sdf.sublayers, !parts.isEmpty else { return nil }
        strip(sdf)
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: Array(sdf.sublayers ?? []), requiringSecureCoding: false) else { return nil }
        if cache.count >= 32 { cache.removeAll() }
        cache[key] = data
        return data
    }

    private static func find(_ l: CALayer) -> CALayer? {
        let name = NSStringFromClass(type(of: l))
        if name.hasSuffix("SDFLayer") && !name.hasPrefix("CA") { return l }
        for s in l.sublayers ?? [] { if let f = find(s) { return f } }
        return nil
    }

    private static func strip(_ l: CALayer) {
        for s in l.sublayers ?? [] {
            if NSStringFromClass(type(of: s)).hasSuffix("SDFPortalLayer") { s.removeFromSuperlayer() } else { strip(s) }
        }
    }

    static func clone(_ key: LoomGlassKey) -> [CALayer]? {
        guard let d = data(key) else { return nil }
        let u = try? NSKeyedUnarchiver(forReadingFrom: d)
        u?.requiresSecureCoding = false
        return u?.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? [CALayer]
    }
}

extension LoomGlass {
    func fill(key: LoomGlassKey, tint: CGColor, border: CGColor) {
        if let parts = LoomGlassTemplates.clone(key) {
            adopt(parts)
            return
        }
        applyFallback(tint: tint, border: border)
        if let f = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 20]) { root.backgroundFilters = [f] }
    }

    func adopt(_ parts: [CALayer]) {
        fallback = false
        root.backgroundColor = nil
        root.borderWidth = 0
        root.backgroundFilters = nil
        let template = CGRect(x: 0, y: 0, width: LoomGlassTemplates.side, height: LoomGlassTemplates.side)
        func walk(_ l: CALayer) {
            l.delegate = LoomActionlessDelegate.shared
            if l.frame == template { sized.append(l) }
            if l.cornerRadius == LoomGlassTemplates.side / 2 { rounded.append(l) }
            if (l.filters as? [NSObject])?.contains(where: { ($0.value(forKey: "name") as? String) == "glassBackground" }) == true { backdrop = l }
            for s in l.sublayers ?? [] { walk(s) }
        }
        for p in parts {
            walk(p)
            if !sized.contains(where: { $0 === p }) { sized.append(p) }
            root.addSublayer(p)
        }
    }
}

extension LoomGlassHostView {
    static func make() -> LoomGlassHostView {
        let host = LoomGlassHostView(frame: .zero)
        if #available(macOS 14.0, *) { host.clipsToBounds = false }
        host.wantsLayer = true
        host.layer?.masksToBounds = false
        host.layerContentsRedrawPolicy = .never
        host.autoresizesSubviews = false
        return host
    }

    override var isFlipped: Bool { true }
    override func makeBackingLayer() -> CALayer { LoomGlassHostLayer() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func hitTest(_ point: CGPoint) -> NSView? { nil }
    override func menu(for event: NSEvent) -> NSMenu? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { nil }
}
#endif
