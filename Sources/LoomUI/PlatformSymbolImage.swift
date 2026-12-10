#if canImport(AppKit)
import AppKit

struct PlatformSymbolImage {
    private let image: NSImage

    var size: CGSize { image.size }

    static func symbol(_ name: String, pointSize: CGFloat, weight: String) -> PlatformSymbolImage? {
        guard #available(macOS 11.0, *) else { return nil }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: LoomTheme.weight(weight))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return nil }
        return PlatformSymbolImage(image: image)
    }

    static func named(_ name: String) -> PlatformSymbolImage? {
        guard let image = NSImage(named: name) else { return nil }
        return PlatformSymbolImage(image: image)
    }

    func draw(in ctx: LoomCGContext, rect: CGRect) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
    }
}
#elseif os(Windows)
import Foundation
import LoomUICore

struct PlatformSymbolImage {
    let size: CGSize

    static func symbol(_ name: String, pointSize: CGFloat, weight: String) -> PlatformSymbolImage? { nil }

    static func named(_ name: String) -> PlatformSymbolImage? { nil }

    func draw(in ctx: LoomCGContext, rect: CGRect) {}
}
#endif
