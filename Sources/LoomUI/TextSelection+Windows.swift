#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry
import LoomUICore

enum LoomWordRange {
    static func word(in string: NSString, at index: Int) -> NSRange {
        let here = string.rangeOfComposedCharacterSequence(at: index)
        guard isWord(string, here) else { return here }
        var lower = here.location, upper = NSMaxRange(here)
        while lower > 0 {
            let before = string.rangeOfComposedCharacterSequence(at: lower - 1)
            guard isWord(string, before) else { break }
            lower = before.location
        }
        while upper < string.length {
            let after = string.rangeOfComposedCharacterSequence(at: upper)
            guard isWord(string, after) else { break }
            upper = NSMaxRange(after)
        }
        return NSRange(location: lower, length: upper - lower)
    }

    private static func isWord(_ string: NSString, _ range: NSRange) -> Bool {
        guard let scalar = string.substring(with: range).unicodeScalars.first else { return false }
        return scalar == "_" || CharacterSet.alphanumerics.contains(scalar)
    }
}

extension LoomView {
    func observeKeyWindow(_ window: LoomWindow?) {
        for o in textSelection.observers { NotificationCenter.default.removeObserver(o) }
        textSelection.observers = []
        guard let window else { return }
        for name in [LoomWindow.didBecomeKeyNotification, LoomWindow.didResignKeyNotification] {
            textSelection.observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.refreshSelectionColor()
                self?.refreshSpoilerPlayback()
                self?.syncInactivePause()
                self?.syncWindowMaterials()
            })
        }
        if LoomView.nativeEmojiPlayback {
            textSelection.observers.append(NotificationCenter.default.addObserver(forName: LoomWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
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
        if lazyField(at: p) != nil || textField(at: p) != nil { return .iBeam }
        guard let (e, _) = hitTextInteraction(at: p, matching: { $0.kind == .text && $0.style.selectable }), let box = textBox(e) else { return nil }
        let local = textPoint(e, box, root: p)
        guard local.x >= 0, local.y >= 0, local.x <= box.size.width, local.y <= box.size.height else { return nil }
        return .iBeam
    }

    func copySelection(for event: LoomInputEvent) -> Bool {
        let copies = event.keyCode == 0x72 || event.charactersIgnoringModifiers?.lowercased() == "c"
        guard copies, event.modifierFlags.contains(.command), event.modifierFlags.isDisjoint(with: [.shift, .option, .control]), let text = selectedText else { return false }
        if let copier = copyAttributedText, let attributed = selectedAttributedText, copier(attributed) { return true }
        if copyText?(text) != true { LoomClipboard.text = text }
        return true
    }

    func elementCursor(at p: CGPoint) -> LoomCursor? {
        guard let (e, _) = hit(runtime.root, p, { !$0.style.cursor.isEmpty }) else { return nil }
        return LoomCursor(named: e.style.cursor)
    }

    func windowShowsContent(_ window: LoomWindow) -> Bool {
        LoomFrameClock.assumeVisible || window.isVisible
    }
}
#endif
