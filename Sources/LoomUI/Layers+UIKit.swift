#if os(iOS)
import LoomPlatform

extension UIImage {
    static func loomSymbol(_ name: String, pointSize: CGFloat, weight: UIFont.Weight) -> UIImage? {
        UIImage(systemName: name, withConfiguration: SymbolConfiguration(pointSize: pointSize, weight: symbolWeight(weight)))
    }

    private static func symbolWeight(_ weight: UIFont.Weight) -> SymbolWeight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }

    func loomDraw(in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: 0, y: rect.minY + rect.maxY)
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        draw(in: rect)
        UIGraphicsPopContext()
        context.restoreGState()
    }
}
#endif
