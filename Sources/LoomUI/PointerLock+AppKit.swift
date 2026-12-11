#if os(macOS)
import LoomPlatform
import LoomCore

extension LoomPointerCapture {
    public static let system = LoomPointerCapture(lock: {
        NSCursor.hide()
        _ = CGAssociateMouseAndMouseCursorPosition(0)
    }, unlock: {
        _ = CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
    })
}

extension LoomCaptureHintPill {
    static func image(of text: String, scale: CGFloat, ink: LoomCGColor) -> (image: LoomCGImage?, size: CGSize) {
        let font = LoomFont.systemFont(ofSize: 12, weight: .medium)
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor(cgColor: ink) ?? NSColor.white])
        let measured = attributed.size()
        let size = CGSize(width: ceil(measured.width), height: ceil(measured.height))
        let pixelWidth = max(1, Int(size.width * scale))
        let pixelHeight = max(1, Int(size.height * scale))
        guard let space = LoomCGColorSpace(name: LoomCGColorSpace.sRGB),
              let context = LoomCGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: LoomCGImageAlphaInfo.premultipliedLast.rawValue) else { return (nil, size) }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        attributed.draw(at: .zero)
        NSGraphicsContext.restoreGraphicsState()
        return (context.makeImage(), size)
    }
}

extension LoomView {
    @_spi(LoomTools) public static var pointerCapture = LoomPointerCapture.system
    @_spi(LoomTools) public static var appIsActive: () -> Bool = { NSApp?.isActive == true }

    func allowsPointerLock(in window: NSWindow) -> Bool {
        LoomView.appIsActive() && window.attachedSheet == nil && NSApp?.modalWindow == nil
    }

    func pointerCapture(in window: NSWindow) -> LoomPointerCapture? { LoomView.pointerCapture }

    func watchWindow(_ window: NSWindow, for lock: LoomPointerLock) {
        if !window.acceptsMouseMovedEvents {
            window.acceptsMouseMovedEvents = true
            lock.restoreWindow = { [weak window] in window?.acceptsMouseMovedEvents = false }
        }
        let center = NotificationCenter.default
        let release: (Notification) -> Void = { [weak self] _ in self?.releasePointerLock() }
        for name in [NSWindow.didResignKeyNotification, NSWindow.willBeginSheetNotification, NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification] {
            lock.observers.append(center.addObserver(forName: name, object: window, queue: .main, using: release))
        }
        lock.observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self, weak window] _ in
            if window?.occlusionState.contains(.visible) != true { self?.releasePointerLock() }
        })
        for name in [NSApplication.willResignActiveNotification, NSApplication.didResignActiveNotification, NSApplication.willTerminateNotification] {
            lock.observers.append(center.addObserver(forName: name, object: nil, queue: .main, using: release))
        }
    }

    static func isPointerMotion(_ type: NSEvent.EventType) -> Bool {
        [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged].contains(type)
    }

    static func isPointerGesture(_ type: NSEvent.EventType) -> Bool {
        [.scrollWheel, .magnify, .rotate, .swipe].contains(type)
    }
}
#endif
