import Foundation
import LoomCore

extension LoomSymbolStyle {
    private static let naturalSizes = LoomSymbolSizes()

    static func naturalSize(_ e: Element) -> CGSize? {
        guard #available(macOS 11.0, *), let style = of(e, name: e.style.image), style.size > 0, isAvailable(e.style.image) else { return nil }
        let name = e.style.image, weight = style.weight ?? e.effectiveFont.weight ?? "regular"
        return naturalSizes.size(name: name, size: style.size, weight: weight) {
            LoomImage(symbol: name, size: style.size, weight: LoomTheme.weight(weight))?.size
        }
    }

    static func of(_ e: Element, name: String) -> LoomSymbolStyle? {
        style(from: e.style.symbol, isSymbol: ImageLayer.isSymbolName(name))
    }

    static func fallback(_ e: Element, name: String) -> String? {
        fallback(from: e.style.symbol, isSymbol: ImageLayer.isSymbolName(name), available: { isAvailable(name) })
    }

    static func rasterSize(_ e: Element, mode: String, scale: CGFloat) -> CGSize? {
        guard !mode.isEmpty, LoomImageTransform.nine(mode) == nil, LoomImageTransform.slice(mode) == nil, scale > 0, let natural = naturalSize(e) else { return nil }
        return rasterSize(natural: natural, mode: mode, hasSliceOrNine: false, scale: scale)
    }
}
