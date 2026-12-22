import Foundation
import LoomCore

final class ChartLegendModel {
    private let dataCache = ChartDataCache(includeValues: false)
    private(set) var series: [ChartSeries] = []
    private(set) var visibleMask: [Bool] = []
    private(set) var options = ChartOptions()
    private(set) var chipFrames: [CGRect] = []
    private var interactiveVisibleOverride: [String]?
    var boundsWidth: CGFloat = 0

    func reset() {
        dataCache.clear()
        series = []
        visibleMask = []
        options = ChartOptions()
        interactiveVisibleOverride = nil
        chipFrames = []
    }

    static func measure(_ element: Element, maxWidth: CGFloat) -> CGSize {
        let w = maxWidth.isFinite ? maxWidth : 320
        let titles = ChartLegendLayout.titles(from: element.style.series)
        let h = ChartLegendLayout.frames(width: w, titles: titles) { title in
            ChartTextCache.measureWidth(title, size: 14, weight: .medium)
        }.height
        return CGSize(width: w, height: h)
    }

    static func measureChart(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        guard element.style.chartOptions != .null else { return nil }
        let opts = ChartOptions.parse(element.style.chartOptions)
        let w = maxWidth.isFinite ? maxWidth : 320
        if !opts.error.isEmpty { return CGSize(width: w, height: 338) }
        if opts.loading {
            let h = ChartLegendLayout.skeletonHeight(width: w, seriesCount: opts.skeletonSeries) { title in
                ChartTextCache.measureWidth(title, size: 14, weight: .medium)
            }
            return CGSize(width: w, height: h)
        }
        return nil
    }

    func configure(seriesValue: Value, chartOptions: Value, chartVisible: Value) {
        let parsed = dataCache.resolve(x: .null, series: seriesValue)
        if parsed.series.map(\.id) != series.map(\.id) {
            interactiveVisibleOverride = nil
        }
        series = parsed.series
        options = ChartOptions.parse(chartOptions)
        if let overrideIds = interactiveVisibleOverride, chartVisible == .null {
            visibleMask = ChartVisibility.parse(.list(overrideIds.map { .string($0) }), series: series)
        } else {
            visibleMask = ChartVisibility.parse(chartVisible, series: series)
        }
        layoutChips()
    }

    func layoutChips() {
        guard series.count > 1, boundsWidth > 1 else {
            chipFrames = []
            return
        }
        let titles = series.map(\.name)
        chipFrames = ChartLegendLayout.frames(width: boundsWidth, titles: titles) { title in
            ChartTextCache.measureWidth(title, size: 14, weight: .medium)
        }.frames
    }

    func hitChip(at point: CGPoint) -> Int? {
        for (i, f) in chipFrames.enumerated() where f.contains(point) {
            return i
        }
        return nil
    }

    func toggle(index: Int) -> [String]? {
        guard index >= 0 && index < series.count && index < visibleMask.count else { return nil }
        let visibleCount = visibleMask.reduce(0) { $0 + ($1 ? 1 : 0) }
        if visibleMask[index] && visibleCount <= 1 {
            return nil
        }
        visibleMask[index].toggle()
        let ids = ChartVisibility.visibleIds(series: series, mask: visibleMask)
        interactiveVisibleOverride = ids
        return ids
    }

    func solo(index: Int) -> [String]? {
        guard index >= 0 && index < series.count && index < visibleMask.count else { return nil }
        let visibleCount = visibleMask.reduce(0) { $0 + ($1 ? 1 : 0) }
        if visibleMask[index] && visibleCount == 1 {
            visibleMask = [Bool](repeating: true, count: series.count)
        } else {
            visibleMask = series.indices.map { $0 == index }
        }
        let ids = ChartVisibility.visibleIds(series: series, mask: visibleMask)
        interactiveVisibleOverride = ids
        return ids
    }

    func chipTitle(at index: Int) -> String {
        guard series.indices.contains(index) else { return "" }
        let active = index < visibleMask.count ? visibleMask[index] : true
        return active ? "✓ " + series[index].name : series[index].name
    }

    func chipActive(at index: Int) -> Bool {
        index < visibleMask.count ? visibleMask[index] : true
    }
}
