#if os(iOS)
import LoomPlatform

extension LoomView {
    static func pngData(_ image: CGImage) -> Data? {
        UIImage(cgImage: image).pngData()
    }

    func cachedDisplayImage(of view: UIView) -> CGImage? {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = window?.backingScaleFactor ?? format.scale
        return UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { context in
            view.layer.render(in: context.cgContext)
        }.cgImage
    }

    func sendAutomationKey(_ code: UInt16, _ text: String, _ flags: LoomInputEvent.ModifierFlags) -> Bool {
        keyPressed(LoomInputEvent(type: .keyDown, locationInWindow: .zero, timestamp: ProcessInfo.processInfo.systemUptime, window: window,
                                  modifierFlags: flags, keyCode: code, characters: text, charactersIgnoringModifiers: text))
        passedKey = nil
        return true
    }
}
#endif
