#if os(macOS)
import LoomPlatform

extension LoomView {
    @_spi(LoomTools) public static func pngData(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    func cachedDisplayImage(of view: NSView) -> CGImage? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }

    func sendAutomationKey(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags) -> Bool {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                          windowNumber: window?.windowNumber ?? 0, context: nil, characters: text,
                                          charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else { return false }
        keyDown(with: event)
        return true
    }
}
#endif
