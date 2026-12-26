import Foundation

public protocol ChartLegendDisplaying: AnyObject {
    func shakeChip(at index: Int)
    func renderLegend()
}

public final class ChartLegendState {
    private let dataCache = ChartDataCache(includeValues: false)
    private var interactiveVisibleOverride: [String]?
    public private(set) var series: [ChartSeries] = []
    public private(set) var visibleMask: [Bool] = []
    public private(set) var options = ChartOptions()

    public init() {}

    public func reset() {
        dataCache.clear()
        series = []
        visibleMask = []
        options = ChartOptions()
        interactiveVisibleOverride = nil
    }

    public func configure(series value: Value, visible: Value, options: Value) {
        let parsed = dataCache.resolve(x: .null, series: value)
        ChartInteractiveModel.resetPick(&interactiveVisibleOverride, from: series, to: parsed.series)
        series = parsed.series
        self.options = ChartOptions.parse(options)
        visibleMask = ChartInteractiveModel.visibility(visible, overrideIDs: interactiveVisibleOverride, series: series)
    }

    public func change(_ index: Int, solo: Bool, display: ChartLegendDisplaying) -> [String]? {
        switch ChartVisibility.legendChange(index: index, solo: solo, series: series, mask: visibleMask) {
        case .invalidIndex:
            return nil
        case .lastVisible:
            display.shakeChip(at: index)
            return nil
        case let .selected(mask, ids):
            visibleMask = mask
            interactiveVisibleOverride = ids
            display.renderLegend()
            return ids
        }
    }

    public static func measure(series: Value, maxWidth: CGFloat, textWidth: (String) -> CGFloat) -> CGSize {
        let width = maxWidth.isFinite ? maxWidth : 320
        let layout = ChartLegendLayout.frames(width: width, titles: ChartLegendLayout.titles(from: series), measureTextWidth: textWidth)
        return CGSize(width: width, height: layout.height)
    }

    public static func measureChart(options: Value, maxWidth: CGFloat, textWidth: (String) -> CGFloat) -> CGSize? {
        guard options != .null else { return nil }
        let style = ChartOptions.parse(options), width = maxWidth.isFinite ? maxWidth : 320
        switch style.stage {
        case .error: return CGSize(width: width, height: 338)
        case .skeleton: return CGSize(width: width, height: ChartLegendLayout.skeletonHeight(width: width, seriesCount: style.skeletonSeries, measureTextWidth: textWidth))
        case .plot: return nil
        }
    }
}
