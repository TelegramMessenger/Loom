import CLoomHost
import Foundation
import LoomCore

extension Painter {
    private static let series: [UInt32] = [0x3497ed, 0xf34c44, 0x4bd964, 0xfac737, 0xaf52de, 0xff9500, 0x30b0c7, 0xff2d55]

    private func pick(_ light: UInt32, _ lightAlpha: Double, _ dark: UInt32, _ darkAlpha: Double) -> Ink { palette.isDark ? Ink(rgb: dark, darkAlpha) : Ink(rgb: light, lightAlpha) }

    private var axisInk: Ink { pick(0x182d3b, 0.35, 0xbacce1, 0.45) }

    private func ink(_ series: ChartSeries, _ index: Int) -> Ink {
        (palette.isDark ? palette.ink(series.darkColor) : nil) ?? palette.ink(series.color) ?? Ink(rgb: Self.series[index % Self.series.count])
    }

    private func label(_ text: String, _ size: Double, _ weight: String, _ ink: Ink, tabular: Bool = false) -> TextBlock {
        type.line(text, Face(family: Palette.system, size: size, weight: Palette.weight(weight), tabular: tabular), ink)
    }

    private func put(_ block: TextBlock, _ c: Canvas, x: CGFloat, y: CGFloat) {
        c.text(block, x: Double(x), y: Double(y), width: Double(block.size.width), align: .start)
    }

    private func put(_ block: TextBlock, _ c: Canvas, centered bounds: CGRect) {
        put(block, c, x: bounds.midX - block.size.width / 2, y: bounds.midY - block.size.height / 2)
    }

    private func trace(_ points: [CGPoint], _ c: Canvas) {
        loom_path_begin()
        for (i, p) in points.enumerated() { if i == 0 { c.move(Double(p.x), Double(p.y)) } else { c.line(Double(p.x), Double(p.y)) } }
    }

    private func trace(_ rects: [CGRect], _ c: Canvas) {
        loom_path_begin()
        for r in rects {
            c.move(Double(r.minX), Double(r.minY))
            c.line(Double(r.maxX), Double(r.minY))
            c.line(Double(r.maxX), Double(r.maxY))
            c.line(Double(r.minX), Double(r.maxY))
            loom_path_close()
        }
    }

    private func paint(_ shape: ChartShape, _ plane: ChartPlane, _ c: Canvas, hovered: Int? = nil) {
        let ink = ink(plane.data.series[shape.series], shape.series).faded(c.alpha)
        guard plane.type == .line || plane.type == .area || plane.type == .step else {
            if shape.points.isEmpty {
                guard !shape.bars.isEmpty else { return }
                trace(shape.bars.map(\.rect), c)
                loom_path_fill(ink.faded(hovered == nil ? 1 : 0.5).packed, false)
                let lit = shape.bars.filter { $0.index == hovered }.map(\.rect)
                guard !lit.isEmpty else { return }
                trace(lit, c)
            } else {
                trace(shape.points, c)
                loom_path_close()
            }
            return loom_path_fill(ink.packed, false)
        }
        let points = shape.points, step = plane.type == .step
        if plane.type == .area, !plane.isPreview, let first = points.first, let last = points.last, let top = points.map(\.y).min(), top < plane.size.height {
            trace(points + [CGPoint(x: last.x, y: plane.size.height), CGPoint(x: first.x, y: plane.size.height)], c)
            loom_path_close()
            loom_gradient(180)
            loom_gradient_stop(0, ink.faded(0.28 * Double(1 - max(0, top) / plane.size.height)).packed)
            loom_gradient_stop(1, ink.opaque(0).packed)
            loom_path_fill(ink.packed, false)
        }
        trace(points, c)
        loom_path_stroke(ink.packed, Float((plane.isPreview && !step ? 1 : 2) * c.t.magnitude), step ? 0 : 1, step ? 0 : 1)
    }

    func chart(_ e: Element, _ c: Canvas, _ bounds: CGRect) {
        let state = ChartState.of(e), options = state.options
        guard bounds.width > 1, bounds.height > 1 else { return }
        state.zoomOut = .zero
        if !options.error.isEmpty {
            let text = type.line(options.error, Face(family: Palette.system, size: 13, weight: 400), palette.ink(nil, "secondary"), width: Double(max(1, bounds.width - 32)))
            return put(text, c, centered: bounds)
        }
        if options.loading { return skeleton(options, c, bounds) }
        let plot = state.plot(bounds.size), area = plot.area
        let target = hovered === e ? plot.target(at: chartPointer) : nil
        c.clipping(area.insetBy(dx: -16, dy: -1), Radii()) { c in
            var c = c
            c.t = Affine.translation(Double(area.minX), Double(area.minY)).then(c.t)
            for shape in plot.shapes { self.paint(shape, plot.plane, c, hovered: target) }
            if plot.plane.type == .pie { self.pie(plot, state, c, hovered: target) }
        }
        if plot.plane.type != .pie { axes(plot, state, c) }
        if options.header { header(plot, state, c, bounds) }
        guard let target else { return }
        if plot.plane.type == .pie {
            tooltip(plot, state, target, at: area.width / 4, c, bounds)
        } else {
            let offset = plot.plane.type == .step && options.dualAxis ? state.data.stepInterval / 2 : 0
            let x = area.minX + plot.plane.x(state.data.x[target] - offset)
            marks(plot, state, target, at: x, c)
            tooltip(plot, state, target, at: x, c, bounds)
        }
    }

    private func pie(_ plot: ChartPlot, _ state: ChartState, _ c: Canvas, hovered: Int?) {
        let radius = Double(min(plot.area.width, plot.area.height) / 2), shift = radius / 15, reach = radius - shift
        for (i, slice) in plot.slices.enumerated() {
            let middle = (slice.startAngle + slice.endAngle) / 2, pop = i == hovered && plot.slices.count > 1 ? shift : 0
            let x = Double(plot.area.width) / 2 + cos(middle) * pop, y = Double(plot.area.height) / 2 + sin(middle) * pop
            let count = max(1, Int(((slice.endAngle - slice.startAngle) / (.pi / 4)).rounded(.up))), turn = (slice.endAngle - slice.startAngle) / Double(count), k = 4 / 3 * tan(turn / 4) * reach
            loom_path_begin()
            c.move(x, y)
            c.line(x + cos(slice.startAngle) * reach, y + sin(slice.startAngle) * reach)
            for part in 0..<count {
                let a = slice.startAngle + Double(part) * turn, b = a + turn
                c.cubic(x + cos(a) * reach - sin(a) * k, y + sin(a) * reach + cos(a) * k, x + cos(b) * reach + sin(b) * k, y + sin(b) * reach - cos(b) * k, x + cos(b) * reach, y + sin(b) * reach)
            }
            loom_path_close()
            loom_path_fill(ink(state.data.series[slice.seriesIndex], slice.seriesIndex).faded(c.alpha).packed, false)
            guard slice.fraction >= 0.015 else { continue }
            let share = min(1, slice.fraction * 8), text = label(slice.percentText, max(1, (4 + (radius / 7 - 4) * share).rounded(.up)), "bold", Ink(1, 1, 1)), at = reach * (1 - share / 2)
            put(text, c, x: CGFloat(x + cos(middle) * at) - text.size.width / 2, y: CGFloat(y + sin(middle) * at) - text.size.height / 2)
        }
    }

    private func axes(_ plot: ChartPlot, _ state: ChartState, _ c: Canvas) {
        let area = plot.area, plane = plot.plane, dual = state.options.dualAxis, currency = state.options.currency, series = state.data.series
        let strong = plane.type == .bars || plane.type == .stackedBars || plane.type == .percent || (plane.type == .step && !dual)
        let bar = pick(0x252529, 0.2, 0xbacce1, 0.45), right = plane.right ?? plane.left
        let mirrored = dual && state.mask.first == false
        for tick in mirrored ? plot.rightTicks : plot.leftTicks {
            let y = area.minY + plane.y(tick.value, mirrored ? right : plane.left)
            if y < area.maxY - 2, y >= area.minY - 0.5 { c.fill(CGRect(x: area.minX, y: y - 0.25, width: area.width, height: 0.5), strong ? bar : pick(0x182d3b, 0.1, 0x8596ab, 0.2)) }
        }
        c.fill(CGRect(x: area.minX, y: area.maxY - 0.25, width: area.width, height: 0.5), strong ? bar : axisInk)
        let gray = palette.ink(nil, "secondary")
        func column(_ ticks: [ChartYTick], _ range: ClosedRange<Double>, _ ink: Ink, trailing: Bool) {
            for tick in ticks {
                let y = area.minY + plane.y(tick.value, range), text = label(tick.label, 11, "regular", ink)
                guard y >= area.minY, y <= area.maxY else { continue }
                let icon: CGFloat = trailing || currency.isEmpty ? 0 : 11
                if icon > 0 { coin(currency, c, x: area.minX + 0.5, y: y - 19 + (text.size.height - 6) / 2, ink) }
                put(text, c, x: trailing ? area.maxX - text.size.width : area.minX + icon, y: y - 18)
            }
        }
        column(plot.leftTicks, plane.left, dual ? series.first.map { ink($0, 0) } ?? gray : gray, trailing: false)
        column(plot.rightTicks, right, dual && series.count > 1 ? ink(series[1], 1) : gray, trailing: true)
        for tick in plot.xTicks {
            let text = label(tick.label, 11, "regular", gray)
            put(text, c, x: area.minX + plane.x(tick.x) - text.size.width, y: area.maxY + 7)
        }
    }

    private func header(_ plot: ChartPlot, _ state: ChartState, _ c: Canvas, _ bounds: CGRect) {
        if !plot.title.isEmpty { put(label(plot.title, 14, "bold", palette.ink(nil, "text")), c, centered: CGRect(x: 0, y: -1, width: bounds.width, height: 40)) }
        guard state.isZoomed else { return }
        let glass = state.options.style.isGlass, text = label("‹ " + state.options.strings.zoomOut, 12, "semibold", palette.ink(nil, glass ? "text" : "accent"))
        let button = CGRect(x: 12, y: 7, width: text.size.width + 20, height: 26)
        if glass { c.fill(button, Radii(13), pick(0, 0.06, 0xffffff, 0.12), border: 1, borderInk: pick(0, 0.08, 0xffffff, 0.16)) }
        put(text, c, centered: button)
        state.zoomOut = button
    }

    private func marks(_ plot: ChartPlot, _ state: ChartState, _ index: Int, at x: CGFloat, _ c: Canvas) {
        let area = plot.area, plane = plot.plane
        guard plane.type != .bars, plane.type != .stackedBars else { return }
        c.fill(CGRect(x: x.rounded(.down), y: area.minY, width: 1, height: area.height), axisInk)
        guard plane.type == .line || plane.type == .area || plane.type == .step else { return }
        for (i, series) in state.data.series.enumerated() where state.mask[i] {
            let y = area.minY + plane.y(series.values[index], plane.axis(i))
            c.fill(CGRect(x: x - 5, y: y - 5, width: 10, height: 10), Radii(5), palette.ink(nil, "card"), border: 2, borderInk: ink(series, i))
        }
    }

    private struct Row {
        var share = ""
        let label: String
        let value: String
        let ink: Ink
        var currency = ""
    }

    private func rows(_ plot: ChartPlot, _ state: ChartState, _ index: Int) -> [Row] {
        let options = state.options, series = state.data.series, text = palette.ink(nil, "text")
        if plot.plane.type == .pie {
            let slice = plot.slices[index], one = series[slice.seriesIndex]
            return [Row(label: one.name, value: ChartMath.formatDetailNumber(slice.sum), ink: ink(one, slice.seriesIndex))]
        }
        if !options.currency.isEmpty, let first = series.first {
            let strings = options.strings, value = first.values[index]
            let rows = [Row(label: options.currency == "TON" ? strings.revenueTon : strings.revenueXtr, value: ChartMath.formatCurrencyDetail(value, currency: options.currency), ink: ink(first, 0), currency: options.currency)]
            return options.rate > 0 ? rows + [Row(label: strings.revenueUsd, value: ChartMath.formatUsd(value, currency: options.currency, rate: options.rate), ink: text)] : rows
        }
        let shown = series.indices.filter { state.mask[$0] }, sum = shown.reduce(0) { $0 + max(0, series[$1].values[index]) }
        let rows = shown.map { i in
            let value = series[i].values[index]
            return Row(share: plot.plane.type == .percent && sum > 0 ? "\(Int((max(0, value) / sum * 100).rounded()))%" : "", label: series[i].name, value: ChartMath.formatDetailNumber(value), ink: ink(series[i], i))
        }
        return plot.plane.type == .stackedBars && shown.count > 1 ? rows + [Row(label: options.strings.total, value: ChartMath.formatDetailNumber(sum), ink: text)] : rows
    }

    private func tooltip(_ plot: ChartPlot, _ state: ChartState, _ index: Int, at anchor: CGFloat, _ c: Canvas, _ bounds: CGRect) {
        let options = state.options, glass = options.style.isGlass, kind = plot.plane.type, rows = rows(plot, state, index)
        guard !rows.isEmpty else { return }
        let text = palette.ink(nil, "text"), gray = palette.ink(nil, "secondary"), soft = glass ? text.faded(0.75) : gray
        var title = ""
        if kind != .pie {
            let x = state.data.x[index]
            title = kind == .step && !options.dualAxis ? Int(exactly: x.rounded(.towardZero)).map { "\($0):00" } ?? "" : ChartMath.formatDetailDate(x, zoomed: state.isZoomed)
        }
        let opens = !state.isZoomed && (options.zoomable || (kind == .percent && options.zoomToPie))
        func bold(_ text: String, _ ink: Ink) -> TextBlock { label(text, 12, "bold", ink, tabular: glass) }
        let head = title.isEmpty ? nil : bold(title, glass ? text : gray), names = rows.map { label($0.label, 12, "regular", soft) }, values = rows.map { bold($0.value, $0.ink) }
        let side: CGFloat = glass ? 16 : 12, top: CGFloat = glass ? 10 : 8, share: CGFloat = kind == .percent ? 45 : 0, line: CGFloat = 18
        let valueColumn = zip(rows, values).map { $1.size.width + ($0.currency.isEmpty ? 0 : 11) }.max() ?? 0
        let width = (2 * side + share + max(60, names.map(\.size.width).max() ?? 0, head?.size.width ?? 0) + valueColumn).rounded(.up)
        let height = top * 2 + line * CGFloat(rows.count + (head != nil || opens ? 1 : 0))
        let x = anchor < width + 8 ? min(anchor + 8, bounds.width - width) : anchor - width - 8
        let box = CGRect(x: max(0, x).rounded(.down), y: plot.area.minY + 5, width: width, height: height)
        let radius = glass ? 14.0 : 5
        c.shadow(box, radius: radius, dx: 0, dy: 2, blur: 8, Ink(0, 0, 0, palette.isDark ? 0.35 : 0.14))
        c.fill(box, Radii(radius), palette.ink(nil, "card").faded(palette.isDark ? 0.94 : 0.96), border: 1, borderInk: pick(0, 0.08, 0xffffff, 0.14))
        var y = box.minY + top
        func write(_ block: TextBlock, _ x: CGFloat) { put(block, c, x: x, y: y + 13 - CGFloat(block.baselines.first ?? 0)) }
        if let head { write(head, box.minX + side) }
        if opens { write(bold("›", gray), box.maxX - side - 4) }
        if head != nil || opens { y += line }
        for (i, row) in rows.enumerated() {
            if !row.share.isEmpty {
                let block = bold(row.share, soft)
                write(block, box.minX + side + 31 - block.size.width)
            }
            write(names[i], box.minX + side + share)
            let x = box.maxX - side - values[i].size.width
            if !row.currency.isEmpty { coin(row.currency, c, x: x - 11, y: y + 4, row.ink) }
            write(values[i], x)
            y += line
        }
    }

    private func coin(_ currency: String, _ c: Canvas, x: CGFloat, y: CGFloat, _ ink: Ink) {
        var c = c
        c.t = Affine.translation(Double(x), Double(y)).then(c.t)
        if currency == "TON" {
            loom_path_begin()
            c.move(1, 0.8)
            c.line(7, 0.8)
            c.cubic(7.53, 0.8, 7.73, 1.13, 7.6, 1.8)
            c.line(4.3, 7.4)
            c.cubic(4.1, 7.73, 3.9, 7.73, 3.7, 7.4)
            c.line(0.4, 1.8)
            c.cubic(0.27, 1.13, 0.47, 0.8, 1, 0.8)
            loom_path_close()
            c.move(4, 1)
            c.line(4, 7.3)
            loom_path_stroke(ink.faded(c.alpha).packed, Float(1.1 * c.t.magnitude), 0, 1)
        } else if currency == "XTR" {
            trace((0..<10).map { i in
                let radius = i % 2 == 0 ? 4 : 1.75, angle = (Double(i) / 5 - 0.5) * .pi
                return CGPoint(x: 4.2 + cos(angle) * radius, y: 4.2 + sin(angle) * radius)
            }, c)
            loom_path_close()
            loom_path_fill(Ink(rgb: 0xffaa00, c.alpha).packed, false)
        }
    }

    private func skeleton(_ options: ChartOptions, _ c: Canvas, _ bounds: CGRect) {
        let base = pick(0, 0.06, 0xffffff, 0.07), shine = pick(0, 0.12, 0xffffff, 0.16)
        let phase = options.animated ? time.truncatingRemainder(dividingBy: 1.35) / 1.35 * 2 - 0.5 : 0.5
        func bone(_ rect: CGRect, _ radius: Double) {
            func ink(_ x: CGFloat) -> Ink { base.mixed(shine, max(0, 1 - abs(Double(x / bounds.width) - phase) * 2)) }
            let from = rect.minX / bounds.width, to = rect.maxX / bounds.width
            let bends = [phase - 0.5, phase, phase + 0.5].filter { $0 > Double(from) && $0 < Double(to) }.map { CGFloat($0) }
            let stops = ([from] + bends + [to]).map { (at: Double(($0 - from) / (to - from)), ink: ink($0 * bounds.width)) }
            c.fill(rect, Radii(radius).clamped(rect.size), nil, gradient: Gradient(stops: stops, angle: 90))
        }
        let width = max(40, bounds.width - 32), bar = max(4, (width - 90) / 16)
        bone(CGRect(x: ((bounds.width - 140) / 2).rounded(.down), y: 14, width: 140, height: 14), 7)
        for (i, share) in [0.32, 0.52, 0.44, 0.72, 0.61, 0.85, 0.54, 0.68, 0.92, 0.64, 0.48, 0.77, 0.58, 0.83, 0.69, 0.45].enumerated() {
            bone(CGRect(x: 16 + CGFloat(i) * (bar + 6), y: 214 - 162 * share, width: bar, height: 162 * share), 4)
        }
        bone(CGRect(x: 16, y: 251, width: width, height: 46), 9)
        for chip in type.chips([String](repeating: "Series", count: options.skeletonSeries), width: bounds.width).frames {
            bone(chip.offsetBy(dx: 0, dy: ChartLegendLayout.baseCardContentHeight), 15)
        }
        if options.animated { again(1.0 / 60) }
    }

    func chartPreview(_ e: Element, _ c: Canvas, _ bounds: CGRect) {
        let state = ChartState.of(e), data = state.zoom ?? state.data, glass = state.options.style.isGlass
        let kind: ChartType = state.zoom != nil ? .stackedBars : state.type == .pie ? .percent : state.type
        let area = ChartState.preview(bounds.size), radii = Radii(glass ? 9 : 6)
        guard bounds.width > 1, bounds.height > 1 else { return }
        let low = area.minX + CGFloat(state.range.lowerBound) * area.width, high = area.minX + CGFloat(state.range.upperBound) * area.width
        c.clipping(area, radii) { c in
            if !data.isEmpty {
                var inner = c
                inner.t = Affine.translation(Double(area.minX), Double(area.minY)).then(c.t)
                let plane = state.previewPlane(data, kind, area.size)
                for shape in plane.shapes { self.paint(shape, plane.plane, inner) }
            }
            let shade = self.palette.ink(nil, "track").opaque(glass ? 0.64 : 0.4)
            c.fill(CGRect(x: area.minX, y: area.minY, width: low + 10 - area.minX, height: area.height), radii, shade)
            c.fill(CGRect(x: high - 10, y: area.minY, width: area.maxX - high + 10, height: area.height), radii, shade)
        }
        c.fill(CGRect(x: low, y: area.minY, width: high - low, height: area.height), radii, nil, border: 1.5, borderInk: pick(0xcad4de, 1, 0x354659, 1))
        let handle = glass ? CGSize(width: 8, height: max(0, area.height - 8)) : CGSize(width: 2, height: 16)
        for x in [low + 4, high - 4 - handle.width] {
            let rect = CGRect(origin: CGPoint(x: x, y: area.minY + ((area.height - handle.height) / 2).rounded(.down)), size: handle)
            guard glass else {
                c.fill(rect, Radii(1), Ink(1, 1, 1))
                continue
            }
            c.shadow(rect, radius: 4, dx: 0, dy: 0.5, blur: 1.5, Ink(0, 0, 0, palette.isDark ? 0.35 : 0.18))
            c.fill(rect, Radii(4), pick(0xffffff, 0.94, 0, 0.34), border: 0.5, borderInk: pick(0, 0.1, 0xffffff, 0.2))
        }
    }

    func chartLegend(_ e: Element, _ c: Canvas, _ bounds: CGRect) {
        let state = ChartState.of(e), glass = state.options.style.isGlass
        for (i, (series, chip)) in zip(state.data.series, type.chips(state.data.series.map(\.name), width: bounds.width).frames).enumerated() {
            let on = state.mask[i], ink = ink(series, i), radius = glass ? Double(chip.height / 2) : 6
            let edge = !glass ? ink : on ? Ink(1, 1, 1, palette.isDark ? 0.22 : 0.38) : ink.faded(0.55)
            c.fill(chip, Radii(radius), on ? ink : nil, border: glass || !on ? 1 : 0, borderInk: edge)
            if glass, on {
                let sheen = Gradient(stops: [(0, Ink(1, 1, 1, 0.24)), (0.6, Ink(1, 1, 1, 0)), (1, Ink(1, 1, 1, 0))], angle: 180)
                c.fill(chip.insetBy(dx: 1, dy: 1), Radii(radius - 1), nil, gradient: sheen)
            }
            put(type.line(on ? "✓ " + series.name : series.name, Typesetter.chip, on ? Ink(1, 1, 1) : ink), c, centered: chip)
        }
    }
}
