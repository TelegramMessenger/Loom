import Foundation
import LoomCore

extension LoomSymbolStyle {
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
