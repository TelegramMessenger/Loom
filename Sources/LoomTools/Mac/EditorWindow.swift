import AppKit
import LoomCore
import LoomUI

final class HairlineSeparatorView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        applyColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    private func applyColor() {
        let dark = effectiveAppearance.loomIsDark
        layer?.backgroundColor = EditorDesignPalette.separator(dark: dark).color.cgColor
    }
}

final class EmptyHintView: NSView {
    private let iconView = NSImageView()
    private let titleLabel: NSTextField
    private let subtitleLabel: NSTextField

    init(icon: String, title: String, subtitle: String) {
        titleLabel = NSTextField(labelWithString: title)
        subtitleLabel = NSTextField(wrappingLabelWithString: subtitle)
        super.init(frame: .zero)
        wantsLayer = true
        if let sym = EditorDesign.symbolImage(icon, pointSize: 22, weight: .regular) {
            iconView.image = sym
            if #available(macOS 10.14, *) { iconView.contentTintColor = .tertiaryLabelColor }
        }
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        subtitleLabel.font = NSFont.systemFont(ofSize: 11.5)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.alignment = .center
        let stack = NSStackView(views: [iconView, titleLabel, subtitleLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        pin(stack, to: self, .centerX, .centerY)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
        ])
        applyColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    private func applyColor() {
        let dark = effectiveAppearance.loomIsDark
        layer?.backgroundColor = EditorDesignPalette.editorBackground(dark: dark).color.cgColor
    }
}

public enum LoomEditorWindow {
    private static var windows: [NSWindow] = []

    @discardableResult
    public static func present(_ config: LoomEditorConfiguration) -> NSWindow {
        let editor = LoomEditorView(config)
        return show(editor, title: config.title, minimum: NSSize(width: 900, height: 520), autosaveName: "LoomEditor", onClose: editor.releasePreviewRuntime)
    }

    fileprivate static func show(_ content: NSView, title: String, minimum: NSSize, autosaveName: String, onClose: @escaping () -> Void) -> NSWindow {
        let window = NSWindow(contentRect: content.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        LoomEditorWindowStyle.configure(window)
        window.title = "Loom · \(title)"
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = minimum
        window.contentView = content
        window.setFrameAutosaveName(autosaveName)
        window.center()
        window.makeKeyAndOrderFront(nil)
        windows.removeAll { !$0.isVisible }
        windows.append(window)
        let observer = WindowCloseObserver(window: window) {
            onClose()
            windows.removeAll { !$0.isVisible }
        }
        objc_setAssociatedObject(window, &WindowCloseObserver.key, observer, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return window
    }

    public static func runApplication(presenting present: () -> Void) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        present()
        app.activate(ignoringOtherApps: true)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.async { if !NSApp.windows.contains(where: { $0.isVisible }) { exit(0) } }
        }
        app.run()
    }
}

final class WindowCloseObserver: NSObject {
    static var key = 0
    private var token: NSObjectProtocol?

    init(window: NSWindow, onClose: @escaping () -> Void) {
        super.init()
        token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self, weak window] _ in
            if let token = self?.token { NotificationCenter.default.removeObserver(token) }
            self?.token = nil
            onClose()
            window?.contentView = nil
        }
    }

    deinit {
        if let token { NotificationCenter.default.removeObserver(token) }
    }
}

extension LoomEditorWindowStyle {
    public static func configure(_ window: NSWindow) {
        window.styleMask.insert(.fullSizeContentView)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.colorSpace = .sRGB
        if #available(macOS 11.0, *) {
            window.toolbarStyle = .unified
            if window.toolbar == nil {
                let toolbar = NSToolbar(identifier: NSToolbar.Identifier("LoomUnifiedHeader"))
                toolbar.showsBaselineSeparator = false
                toolbar.displayMode = .iconOnly
                window.toolbar = toolbar
            }
        }
    }
}

extension EditorDesignPalette.ColorValue {
    var color: NSColor { EditorDesign.color(hex, alpha: alpha) }
}

struct EditorDesign {
    static let sRGBColorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    static func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
                green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255,
                alpha: alpha)
    }

    static func symbolImage(_ name: String, pointSize: CGFloat = 13, weight: NSFont.Weight = .medium) -> NSImage? {
        guard #available(macOS 11.0, *) else { return nil }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }

    static func renderedSymbolCGImage(_ name: String, pointSize: CGFloat, weight: NSFont.Weight, color: NSColor, canvasSize: NSSize) -> CGImage {
        let scale: CGFloat = 2
        let pw = max(2, Int((canvasSize.width * scale).rounded()))
        let ph = max(2, Int((canvasSize.height * scale).rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: pw,
            height: ph,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: sRGBColorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            preconditionFailure("failed to allocate sRGB symbol bitmap context")
        }
        let graphics = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        ctx.scaleBy(x: scale, y: scale)
        if let image = symbolImage(name, pointSize: pointSize, weight: weight) {
            let drawRect = NSRect(
                x: ((canvasSize.width - image.size.width) / 2).rounded(),
                y: ((canvasSize.height - image.size.height) / 2).rounded(),
                width: image.size.width,
                height: image.size.height
            )
            image.draw(in: drawRect)
            color.set()
            NSRect(origin: .zero, size: canvasSize).fill(using: .sourceIn)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let rendered = ctx.makeImage() else {
            preconditionFailure("failed to materialize sRGB symbol image")
        }
        return rendered
    }

    static func searchStyle(dark: Bool) -> LoomSearchField.Style {
        let iconTint = EditorDesignPalette.muted(dark: dark).color
        return LoomSearchField.Style(
            background: EditorDesignPalette.surface(dark: dark).color.cgColor,
            searchImage: renderedSymbolCGImage("magnifyingglass", pointSize: 12.5, weight: .medium, color: iconTint, canvasSize: NSSize(width: 16, height: 16)),
            clearImage: renderedSymbolCGImage("xmark.circle.fill", pointSize: 13, weight: .medium, color: iconTint, canvasSize: NSSize(width: 16, height: 16)),
            placeholder: "Search",
            textColor: EditorDesignPalette.text(dark: dark).color.cgColor,
            placeholderColor: EditorDesignPalette.muted(dark: dark).color.cgColor,
            font: .systemFont(ofSize: 13, weight: .regular),
            cornerRadius: 15
        )
    }

    static func chromeTheme(dark: Bool) -> LoomTheme {
        LoomTheme(colors: EditorDesignPalette.chromeColors(dark: dark).mapValues { LoomTheme.rgb($0.hex, CGFloat($0.alpha)) }, isDark: dark)
    }

    static func parseHexColor(_ string: String) -> NSColor? {
        EditorDesignPalette.parseHex(string)?.color
    }

    static func hexString(_ color: CGColor) -> String {
        guard let rgb = color.converted(to: sRGBColorSpace, intent: .defaultIntent, options: nil),
              let comps = rgb.components, comps.count >= 3 else { return "" }
        let a = comps.count >= 4 ? Double(comps[3]) : 1
        return EditorDesignPalette.formatHex(red: Double(comps[0]), green: Double(comps[1]), blue: Double(comps[2]), alpha: a)
    }
}
