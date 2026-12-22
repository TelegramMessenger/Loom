import Foundation

extension ChartVisibility {
    public enum LegendChange: Equatable {
        case invalidIndex
        case lastVisible
        case selected(mask: [Bool], ids: [String])
    }

    public static func legendChange(index: Int, solo: Bool, series: [ChartSeries], mask: [Bool]) -> LegendChange {
        guard series.count == mask.count, series.indices.contains(index) else { return .invalidIndex }
        let only = mask[index] && !mask.indices.contains { $0 != index && mask[$0] }
        let next: [Bool]
        if solo {
            next = series.indices.map { only || $0 == index }
        } else {
            guard !only else { return .lastVisible }
            var toggled = mask
            toggled[index].toggle()
            next = toggled
        }
        return .selected(mask: next, ids: visibleIds(series: series, mask: next))
    }
}

extension ChartLegendLayout {
    public static func hit(at point: CGPoint, frames: [CGRect]) -> Int? {
        frames.firstIndex { $0.contains(point) }
    }
}
