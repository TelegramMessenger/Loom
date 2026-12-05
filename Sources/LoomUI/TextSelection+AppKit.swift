#if os(macOS)
import LoomPlatform
import LoomCore

extension LoomView {
    func observeKeyWindow(_ window: NSWindow?) {
        for o in textSelection.observers { NotificationCenter.default.removeObserver(o) }
        textSelection.observers = []
        guard let window = window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            textSelection.observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.refreshSelectionColor()
                self?.refreshSpoilerPlayback()
                self?.syncInactivePause()
                self?.syncWindowMaterials()
            })
        }
        for (name, object) in [(NSWindow.didBecomeMainNotification, window as AnyObject?), (NSWindow.didResignMainNotification, window as AnyObject?), (NSApplication.didBecomeActiveNotification, nil), (NSApplication.didResignActiveNotification, nil)] {
            textSelection.observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                self?.syncWindowMaterials()
            })
        }
        if LoomView.nativeEmojiPlayback {
            textSelection.observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                self?.refreshInlinePlayback()
            })
        }
        refreshSpoilerPlayback()
        syncInactivePause()
        syncWindowMaterials()
    }

    func textCursor(at p: CGPoint) -> LoomCursor? {
        if spoiler(at: p) != nil { return .pointingHand }
        if link(at: p) != nil { return .pointingHand }
        if lazyField(at: p) != nil { return .iBeam }
        guard let (e, _) = hitTextInteraction(at: p, matching: { $0.kind == .text && $0.style.selectable }), let box = textBox(e) else { return nil }
        let local = textPoint(e, box, root: p)
        guard local.x >= 0, local.y >= 0, local.x <= box.size.width, local.y <= box.size.height else { return nil }
        return .iBeam
    }

    @objc func copy(_ sender: Any?) {
        guard let text = selectedText else { return }
        if let copier = copyAttributedText, let attributed = selectedAttributedText, copier(attributed) { return }
        if copyText?(text) == true { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.declareTypes([.string], owner: nil)
        pb.setString(text, forType: .string)
    }

    func windowShowsContent(_ window: NSWindow) -> Bool {
        LoomFrameClock.assumeVisible || window.occlusionState.contains(.visible)
    }
}
#endif
