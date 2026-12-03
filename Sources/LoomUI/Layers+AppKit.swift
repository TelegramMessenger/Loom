#if os(macOS)
import LoomPlatform

extension NSImage {
    @available(macOS 11.0, *)
    static func loomSymbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(SymbolConfiguration(pointSize: pointSize, weight: weight))
    }

    func loomDraw(in rect: CGRect, context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
    }
}
#endif
