import Foundation
import LoomCore

protocol ChartTextRendering: AnyObject {
    func font(size: CGFloat, weight: LoomFontWeight, rounded: Bool) -> LoomFont
    func measureWidth(_ text: String, size: CGFloat, weight: LoomFontWeight) -> CGFloat
    func label(
        _ text: String,
        size: CGFloat,
        weight: LoomFontWeight,
        color: LoomColor,
        scale: CGFloat,
        space: LoomColorSpace,
        currencyIcon: String,
        rounded: Bool
    ) -> (image: LoomPixelImage, size: CGSize)?
}

final class ChartPortableTextRenderer: ChartTextRendering {
    func font(size: CGFloat, weight: LoomFontWeight, rounded: Bool) -> LoomFont {
        var value = LoomFont.systemFont(ofSize: size, weight: weight)
        if rounded, let roundedFont = value.loomRounded(size: size) {
            value = roundedFont
        }
        return value
    }

    func measureWidth(_ text: String, size: CGFloat, weight: LoomFontWeight) -> CGFloat {
        let factor: CGFloat = weight >= .semibold ? 0.62 : weight >= .medium ? 0.58 : 0.54
        return ceil(CGFloat(text.count) * size * factor)
    }

    func label(
        _ text: String,
        size: CGFloat,
        weight: LoomFontWeight,
        color: LoomColor,
        scale: CGFloat,
        space: LoomColorSpace,
        currencyIcon: String,
        rounded: Bool
    ) -> (image: LoomPixelImage, size: CGSize)? {
        guard !text.isEmpty else { return nil }
        let width = measureWidth(text, size: size, weight: weight) + (currencyIcon.isEmpty ? 0 : 11) + 2
        let height = ceil(size + 4)
        #if os(macOS)
        return nil
        #else
        let pixelWidth = max(1, Int(ceil(width * max(1, scale))))
        let pixelHeight = max(1, Int(ceil(height * max(1, scale))))
        let bytesPerRow = pixelWidth * 4
        guard let image = LoomPixelImage(
            width: pixelWidth,
            height: pixelHeight,
            bytesPerRow: bytesPerRow,
            pixels: [UInt8](repeating: 0, count: bytesPerRow * pixelHeight)
        ) else { return nil }
        return (image, CGSize(width: width, height: height))
        #endif
    }
}

struct ChartPalette {
    let isDark: Bool
    let text: LoomColor
    let secondary: LoomColor
    let accent: LoomColor
    let card: LoomColor
    let background: LoomColor
    let separator: LoomColor
    let surface: LoomColor
    let gridLine: LoomColor
    let baseLine: LoomColor
    let barGridLine: LoomColor
    let hoverLine: LoomColor
    let tooltipBackground: LoomColor
    let tooltipBorder: LoomColor
    let previewTint: LoomColor
    let previewFrame: LoomColor
    let previewHandle: LoomColor
    let zoomOutBackground: LoomColor
    let zoomOutBorder: LoomColor
    let skeletonBase: LoomColor
    let skeletonShine: LoomColor

    static let defaultSeriesColors: [UInt32] = [
        0x3497ED, 0xF34C44, 0x4BD964, 0xFAC737, 0xAF52DE, 0xFF9500, 0x30B0C7, 0xFF2D55
    ]

    init(
        isDark: Bool,
        text: LoomColor,
        secondary: LoomColor,
        accent: LoomColor,
        card: LoomColor,
        background: LoomColor,
        separator: LoomColor,
        surface: LoomColor,
        track: LoomColor
    ) {
        self.isDark = isDark
        self.text = text
        self.secondary = secondary
        self.accent = accent
        self.card = card
        self.background = background
        self.separator = separator
        self.surface = surface
        self.gridLine = isDark ? loomChartRGB(0x8596AB, 0.20) : loomChartRGB(0x182D3B, 0.10)
        self.baseLine = isDark ? loomChartRGB(0xBACCE1, 0.45) : loomChartRGB(0x182D3B, 0.35)
        self.barGridLine = isDark ? loomChartRGB(0xBACCE1, 0.45) : loomChartRGB(0x252529, 0.20)
        self.hoverLine = baseLine
        self.tooltipBackground = card.copy(alpha: isDark ? 0.94 : 0.96) ?? card
        self.tooltipBorder = isDark ? loomChartRGB(0xFFFFFF, 0.14) : loomChartRGB(0x000000, 0.08)
        self.previewTint = track.copy(alpha: 0.4) ?? track
        self.previewFrame = loomChartRGB(isDark ? 0x354659 : 0xCAD4DE)
        self.previewHandle = isDark ? loomChartRGB(0x000000, 0.34) : loomChartRGB(0xFFFFFF, 0.94)
        self.zoomOutBackground = isDark ? loomChartRGB(0xFFFFFF, 0.12) : loomChartRGB(0x000000, 0.06)
        self.zoomOutBorder = isDark ? loomChartRGB(0xFFFFFF, 0.16) : loomChartRGB(0x000000, 0.08)
        self.skeletonBase = isDark ? loomChartRGB(0xFFFFFF, 0.07) : loomChartRGB(0x000000, 0.06)
        self.skeletonShine = isDark ? loomChartRGB(0xFFFFFF, 0.16) : loomChartRGB(0x000000, 0.12)
    }

    static var light: ChartPalette {
        ChartPalette(
            isDark: false,
            text: loomChartRGB(0x000000),
            secondary: loomChartRGB(0x8E8E93),
            accent: loomChartRGB(0x2481CC),
            card: loomChartRGB(0xFFFFFF),
            background: loomChartRGB(0xFFFFFF),
            separator: loomChartRGB(0xE3E3E8),
            surface: loomChartRGB(0xF4F4F5),
            track: loomChartRGB(0xE5E5EA)
        )
    }

    static var dark: ChartPalette {
        ChartPalette(
            isDark: true,
            text: loomChartRGB(0xFFFFFF),
            secondary: loomChartRGB(0x8E8E93),
            accent: loomChartRGB(0x3E88F7),
            card: loomChartRGB(0x242426),
            background: loomChartRGB(0x1C1C1E),
            separator: loomChartRGB(0x3A3A3C),
            surface: loomChartRGB(0x2C2C2E),
            track: loomChartRGB(0x3A3A3C)
        )
    }

    func seriesColor(_ s: ChartSeries, index: Int, resolvedDark: LoomColor?, resolvedLight: LoomColor?) -> LoomColor {
        if isDark, let resolvedDark { return resolvedDark }
        if let resolvedLight { return resolvedLight }
        let hex = ChartPalette.defaultSeriesColors[index % ChartPalette.defaultSeriesColors.count]
        return loomChartRGB(hex)
    }
}

enum ChartTextCache {
    struct Key: Hashable {
        let text: String
        let sizeTenths: Int
        let weightRaw: Int
        let color: LoomColor
        let scaleTenths: Int
        let currencyIcon: String
        let space: ObjectIdentifier
    }

    static var renderer: ChartTextRendering = ChartPortableTextRenderer()

    private static var images: [Key: (image: LoomPixelImage, size: CGSize)] = [:]
    private static var widths: [ChartTextWidthKey: CGFloat] = [:]

    static func font(size: CGFloat, weight: LoomFontWeight, rounded: Bool = false) -> LoomFont {
        renderer.font(size: size, weight: weight, rounded: rounded)
    }

    static func weightCode(_ weight: LoomFontWeight) -> Int {
        switch weight {
        case .medium: return ChartFontWeightCode.medium.rawValue
        case .semibold: return ChartFontWeightCode.semibold.rawValue
        case .bold: return ChartFontWeightCode.bold.rawValue
        default: return ChartFontWeightCode.regular.rawValue
        }
    }

    static func measureWidth(_ text: String, size: CGFloat, weight: LoomFontWeight) -> CGFloat {
        let wk = ChartTextWidthKey(text: text, size: size, weightRaw: weightCode(weight))
        if let hit = widths[wk] { return hit }
        let w = renderer.measureWidth(text, size: size, weight: weight)
        if widths.count > 1024 { widths.removeAll(keepingCapacity: true) }
        widths[wk] = w
        return w
    }

    static func label(
        _ text: String,
        size: CGFloat,
        weight: LoomFontWeight,
        color: LoomColor,
        scale: CGFloat,
        space: LoomColorSpace,
        currencyIcon: String = "",
        rounded: Bool = false
    ) -> (image: LoomPixelImage, size: CGSize)? {
        guard !text.isEmpty else { return nil }
        let s = max(1, scale)
        let key = Key(
            text: text,
            sizeTenths: Int((size * 10).rounded()) + (rounded ? 10000 : 0),
            weightRaw: weightCode(weight),
            color: color,
            scaleTenths: Int((s * 10).rounded()),
            currencyIcon: currencyIcon,
            space: ObjectIdentifier(space)
        )
        if let hit = images[key] { return hit }
        guard let out = renderer.label(
            text, size: size, weight: weight, color: color, scale: s, space: space,
            currencyIcon: currencyIcon, rounded: rounded
        ) else { return nil }
        if images.count > 1024 { images.removeAll(keepingCapacity: true) }
        images[key] = out
        return out
    }

    static func currencyIconLead(_ currency: String) -> CGFloat {
        currency.isEmpty ? 0 : 11
    }

    static func currencyIconStrokes(_ currency: String) -> [[CGPoint]] {
        if currency == "TON" {
            return [
                [
                    CGPoint(x: 1.0, y: 0.8),
                    CGPoint(x: 7.0, y: 0.8),
                    CGPoint(x: 7.6, y: 1.8),
                    CGPoint(x: 4.3, y: 7.4),
                    CGPoint(x: 3.7, y: 7.4),
                    CGPoint(x: 0.4, y: 1.8),
                    CGPoint(x: 1.0, y: 0.8)
                ],
                [CGPoint(x: 4.0, y: 1.0), CGPoint(x: 4.0, y: 7.3)]
            ]
        }
        if currency == "XTR" {
            let cx: CGFloat = 4.2
            let cy: CGFloat = 4.2
            let outer: CGFloat = 4.0
            let inner: CGFloat = 1.75
            var points: [CGPoint] = []
            for i in 0..<10 {
                let r = i % 2 == 0 ? outer : inner
                let angle = -CGFloat.pi * 0.5 + CGFloat(i) * CGFloat.pi / 5.0
                points.append(CGPoint(x: cx + cos(angle) * r, y: cy + sin(angle) * r))
            }
            if let first = points.first { points.append(first) }
            return [points]
        }
        return []
    }

    static func clear() {
        images.removeAll()
        widths.removeAll()
    }
}

protocol ChartSiblingChart: AnyObject {
    var owner: Element? { get }
    func applyInteractiveRange(_ range: ClosedRange<Double>, dragging: Bool)
    func applyInteractiveVisible(_ ids: [String])
}

protocol ChartSiblingPreview: AnyObject {
    var isPieZoomed: Bool { get }
    func beginPieZoom(data: ChartData, range: ClosedRange<Double>)
    func endPieZoom()
    func applyInteractiveVisible(_ ids: [String])
}

protocol ChartSiblingLegend: AnyObject {}

extension ChartSiblings {
    static func find(from element: Element) -> (chart: ChartSiblingChart?, preview: ChartSiblingPreview?, legend: ChartSiblingLegend?) {
        find(from: element, chartLayer: { $0.renderObject as? ChartSiblingChart }, previewLayer: { $0.renderObject as? ChartSiblingPreview },
             legendLayer: { $0.renderObject as? ChartSiblingLegend })
    }
}
