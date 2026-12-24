import Foundation
import LoomCore
import LoomGeometry

struct ChartPlotOutlineStyle: Equatable {
    let lineWidth: CGFloat
    let sharpCorners: Bool
    let miterLimit: CGFloat

    init(step: Bool) {
        lineWidth = ChartSeriesPaint.lineWidth
        sharpCorners = LoomChartPreviewSizePlan.usesSharpCorners(isStep: step)
        miterLimit = LoomChartPreviewSizePlan.miterLimit
    }
}

struct ChartPlotPreviewContextPlan: Equatable {
    let width: Int
    let height: Int
    let translateY: CGFloat
    let scaleX: CGFloat
    let scaleY: CGFloat
    let lineWidth: CGFloat
    let sharpJoin: Bool

    init?(size: CGSize, scale: CGFloat, type: ChartType) {
        let pixels = LoomChartPreviewSizePlan.pixelSize(size: size, scale: scale)
        guard LoomChartPreviewSizePlan.isValidPreviewSize(width: pixels.width, height: pixels.height) else { return nil }
        let dims = LoomChartPreviewSizePlan.bitmapDimensions(width: pixels.width, height: pixels.height)
        width = dims.width
        height = dims.height
        translateY = pixels.height
        scaleX = scale
        scaleY = -scale
        lineWidth = ChartSeriesPaint.previewLineWidth(type)
        sharpJoin = LoomChartPreviewSizePlan.usesSharpCorners(isStep: type == .step)
    }
}
