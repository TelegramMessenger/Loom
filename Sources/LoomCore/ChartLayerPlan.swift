import Foundation

package enum LoomChartLayerPlan {
    package static func isEffectivelyZoomed(optionsZoomed: Bool, hasPieZoom: Bool) -> Bool {
        optionsZoomed || hasPieZoom
    }

    package static func effectiveType(hasPieZoom: Bool, isGlassFill: Bool, chartType: ChartType) -> ChartType {
        if hasPieZoom { return .pie }
        if isGlassFill && chartType == .line { return .area }
        return chartType
    }

    package static func leadingInterval(usesTrailingBuckets: Bool, stepInterval: Double) -> Double {
        usesTrailingBuckets ? stepInterval : 0
    }
}
