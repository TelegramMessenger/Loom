import Foundation
import LoomCore

struct ChartTooltipTarget: Equatable {
    let index: Int
    let pieSum: Double
    let anchorX: CGFloat

    init?(slice: Int?, in slices: [ChartPieSlice], plotRect: CGRect) {
        guard let slice, slices.indices.contains(slice) else { return nil }
        index = slices[slice].seriesIndex
        pieSum = slices[slice].sum
        anchorX = plotRect.width / 4
    }

    init(_ overlay: ChartPlotOverlay, plotRect: CGRect) {
        index = overlay.hoveredIndex
        pieSum = 0
        anchorX = plotRect.minX + overlay.x
    }

    func frame(size: CGSize, plotRect: CGRect, containerWidth: CGFloat, scale: CGFloat) -> CGRect {
        let x = ChartTooltipLayout.originX(anchor: anchorX, width: size.width, containerWidth: containerWidth)
        return CGRect(x: floor(x * scale) / scale, y: plotRect.minY + 5, width: size.width, height: size.height)
    }
}

struct ChartTooltipDrawing: Equatable {
    enum Ink: Equatable {
        case text
        case softText
        case secondary
        case series(Int)
    }

    enum Mark: Equatable {
        case text(String, bold: Bool, ink: Ink, baseline: CGPoint)
        case currency(String, ink: Ink, origin: CGPoint)
    }

    let layout: ChartTooltipLayout
    let marks: [Mark]

    init(_ tooltip: ChartTooltip, glass: Bool, textWidth: (_ text: String, _ bold: Bool) -> CGFloat) {
        let valueWidths = tooltip.rows.map { textWidth($0.value, true) }
        let layout = ChartTooltipLayout(tooltip, glass: glass, titleWidth: textWidth(tooltip.title, true),
                                        labelWidths: tooltip.rows.map { textWidth($0.label, false) }, valueWidths: valueWidths)
        let rowInk = glass ? Ink.softText : .secondary
        let titleBaseline = layout.titleY + ChartTooltipLayout.baseline
        var marks: [Mark] = []
        if !tooltip.title.isEmpty {
            marks.append(.text(tooltip.title, bold: true, ink: glass ? .text : .secondary, baseline: CGPoint(x: layout.titleX, y: titleBaseline)))
        }
        if tooltip.showsArrow {
            marks.append(.text("›", bold: true, ink: .secondary, baseline: CGPoint(x: layout.arrowX, y: titleBaseline)))
        }
        for (index, row) in tooltip.rows.enumerated() {
            let top = layout.rowY(index)
            let baseline = top + ChartTooltipLayout.baseline
            let valueInk: Ink
            switch row.tone {
            case let .series(series): valueInk = .series(series)
            case .text: valueInk = .text
            }
            if !row.share.isEmpty {
                marks.append(.text(row.share, bold: true, ink: rowInk, baseline: CGPoint(x: layout.shareTrailing - textWidth(row.share, true), y: baseline)))
            }
            marks.append(.text(row.label, bold: false, ink: rowInk, baseline: CGPoint(x: layout.labelX, y: baseline)))
            let valueX = layout.valueTrailing - valueWidths[index]
            if !row.currency.isEmpty {
                marks.append(.currency(row.currency, ink: valueInk, origin: CGPoint(x: valueX - ChartTooltipLayout.currencyAdvance, y: top + 4)))
            }
            marks.append(.text(row.value, bold: true, ink: valueInk, baseline: CGPoint(x: valueX, y: baseline)))
        }
        self.layout = layout
        self.marks = marks
    }
}
