import LoomGeometry
import Foundation
import LoomCore

typealias ChartPlotGeometry = ChartPlotLayout<CoreGraphicsChartPaths>
typealias ChartPlotPath = ChartSeriesPath<CGPath>

enum CoreGraphicsChartPaths: ChartPathBuilder {
    static func polyline(_ points: [CGPoint], closed: Bool) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points)
        if closed { path.closeSubpath() }
        return path
    }

    static func outline(_ line: CGPath, step: Bool) -> CGPath {
        let style = ChartPlotOutlineStyle(step: step)
        return line.copy(
            strokingWithWidth: style.lineWidth,
            lineCap: style.sharpCorners ? .butt : .round,
            lineJoin: style.sharpCorners ? .miter : .round,
            miterLimit: style.miterLimit
        )
    }

    static func underlay(_ line: CGPath, end: CGPoint, start: CGPoint) -> CGPath? {
        guard let fill = line.mutableCopy() else { return nil }
        fill.addLine(to: end)
        fill.addLine(to: start)
        fill.closeSubpath()
        return fill
    }

    static func rectangles(_ rects: [CGRect]) -> CGPath {
        let path = CGMutablePath()
        path.addRects(rects)
        return path
    }

    static func rectangle(_ rect: CGRect) -> CGPath {
        CGPath(rect: rect, transform: nil)
    }
}

extension ChartPlotLayout where Builder == CoreGraphicsChartPaths {
    func preview(_ input: ChartPlotInput, colors: [CGColor], space: CGColorSpace) -> CGImage? {
        guard let plan = ChartPlotPreviewContextPlan(size: input.size, scale: input.scale, type: input.type),
              let bitmap = LoomBitmap(width: plan.width, height: plan.height, space: space) else { return nil }
        let ctx = bitmap.context
        ctx.translateBy(x: 0, y: plan.translateY)
        ctx.scaleBy(x: plan.scaleX, y: plan.scaleY)
        ctx.setLineWidth(plan.lineWidth)
        ctx.setLineJoin(plan.sharpJoin ? .miter : .round)
        for part in makePaths(input) {
            ctx.addPath(part.path)
            if part.stroke {
                ctx.setStrokeColor(colors[part.seriesIndex])
                ctx.strokePath()
            } else {
                ctx.setFillColor(colors[part.seriesIndex])
                ctx.fillPath()
            }
        }
        return bitmap.makeImage()
    }
}
