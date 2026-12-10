#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry
import LoomUICore

extension LoomView {
    @_spi(LoomTools) public static func pngData(_ image: LoomCGImage) -> Data? { LoomCoreImage.encodePNG?(image) }

    func cachedDisplayImage(of view: LoomPlatformView) -> LoomCGImage? {
        guard let layer = view.layer else { return nil }
        let scale = view.window?.backingScaleFactor ?? 1
        let width = Int((view.bounds.width * scale).rounded(.up)), height = Int((view.bounds.height * scale).rounded(.up))
        guard width > 0, height > 0 else { return nil }
        let context = LoomCGContext(width: width, height: height)
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        layer.displayIfNeeded()
        layer.render(in: context)
        return context.makeImage()
    }

    func sendAutomationKey(_ code: UInt16, _ text: String, _ flags: LoomInputEvent.ModifierFlags) -> Bool {
        keyDown(with: LoomInputEvent(type: .keyDown, locationInWindow: .zero, timestamp: 0, window: window, modifierFlags: flags, keyCode: code, characters: text, charactersIgnoringModifiers: text))
        return true
    }
}
#endif
