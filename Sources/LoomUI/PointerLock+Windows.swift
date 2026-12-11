#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomCaptureHintPill {
    static func image(of text: String, scale: CGFloat, ink: LoomCGColor) -> (image: LoomCGImage?, size: CGSize) {
        LoomSwipeButton.titleImage(text, font: LoomFont.systemFont(ofSize: 12, weight: .medium), color: ink, scale: scale)
    }
}

extension LoomView {
    func allowsPointerLock(in window: LoomWindow) -> Bool { true }

    func pointerCapture(in window: LoomWindow) -> LoomPointerCapture? {
        guard window.lockPointer() else { return nil }
        return LoomPointerCapture(lock: {}, unlock: { [weak window] in window?.unlockPointer() })
    }

    func watchWindow(_ window: LoomWindow, for lock: LoomPointerLock) {
        let center = NotificationCenter.default
        for name in [LoomWindow.didResignKeyNotification, LoomWindow.willCloseNotification, LoomWindow.didLosePointerNotification] {
            lock.observers.append(center.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in self?.releasePointerLock() })
        }
        lock.observers.append(center.addObserver(forName: LoomWindow.didChangeOcclusionStateNotification, object: window, queue: nil) { [weak self, weak window] _ in
            if window?.isVisible != true { self?.releasePointerLock() }
        })
    }

    static func isPointerMotion(_ type: LoomInputEvent.EventType) -> Bool { type == .mouseMoved || type == .leftMouseDragged }

    static func isPointerGesture(_ type: LoomInputEvent.EventType) -> Bool { [.scrollWheel, .magnify, .rotate].contains(type) }
}
#endif
