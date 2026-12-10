import Foundation
import LoomGeometry
import LoomGraphics
import LoomUICore
import UWP

enum LoomDrawingReplay {
    private struct State {
        var blend: Int32 = 0
        var shaded = false
    }

    static func draw(_ drawing: LoomDrawing, into canvas: Canvas, _ thread: LoomCompositionThread) {
        try! canvas.begin(Float(drawing.width), Float(drawing.height), 1)
        var state = State()
        replay(drawing, upright(drawing), &state, canvas, thread)
        try! canvas.end()
    }

    static func pixels(_ drawing: LoomDrawing, _ thread: LoomCompositionThread) throws -> [UInt8] {
        let canvas = try thread.graphics.createCanvas()!
        try canvas.beginPixels(Int32(drawing.width), Int32(drawing.height))
        var state = State()
        replay(drawing, upright(drawing), &state, canvas, thread)
        return try canvas.endPixels()
    }

    private static func upright(_ drawing: LoomDrawing) -> CGAffineTransform {
        CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(drawing.height))
    }

    private static func replay(_ drawing: LoomDrawing, _ flip: CGAffineTransform, _ state: inout State, _ canvas: Canvas, _ thread: LoomCompositionThread) {
        var composites: [LoomCGBlendMode] = []
        var pushed = 0
        for command in drawing.commands {
            switch command {
            case let .fill(path, rule, paint):
                guard let color = color(paint) else { continue }
                use(paint, &state, canvas)
                try! canvas.fillPath(builder(path, flip, thread), rule == .evenOdd, color)
            case let .stroke(path, stroke, paint):
                guard let color = color(paint) else { continue }
                use(paint, &state, canvas)
                self.stroke(path, stroke, color, flip, canvas, thread)
            case let .linearGradient(gradient):
                use(gradient.blendMode, &state, canvas)
                self.gradient(gradient, CGFloat(drawing.width), CGFloat(drawing.height), flip, canvas, thread)
            case let .radialGradient(gradient):
                use(gradient.blendMode, &state, canvas)
                radial(gradient, flip, canvas, thread)
            case let .image(drawn):
                use(drawn.blendMode, &state, canvas)
                image(drawn, flip, &state, canvas, thread)
            case let .clip(path, rule):
                pushed += 1
                try! canvas.pushClip(builder(path, flip, thread), rule == .evenOdd)
            case let .clipStroke(path, stroke):
                pushed += 1
                try! canvas.pushClip(outline(path, stroke, flip, thread) ?? thread.graphics.createPathBuilder()!, false)
            case let .clipImage(mask, transform):
                pushed += 1
                self.mask(mask, transform.concatenating(flip), canvas, thread)
            case let .unclip(count):
                pushed -= count
                for _ in 0..<count { try! canvas.popClip() }
            case let .clear(path):
                clear(path, flip, canvas, thread)
                if state.blend != 0 { try! canvas.setBlend(state.blend) }
            case let .beginLayer(alpha, mode):
                composites.append(mode)
                pushed += 1
                try! canvas.pushOpacity(Float(min(max(alpha, 0), 1)))
            case .endLayer:
                guard let mode = composites.popLast() else { continue }
                pushed -= 1
                use(mode, &state, canvas)
                try! canvas.popOpacity()
            case let .glyphs(glyphs):
                guard let line = glyphs.line as? TextLine, let color = color(glyphs.paint) else { continue }
                use(glyphs.paint, &state, canvas)
                let m = glyphs.transform.concatenating(flip)
                try! canvas.drawRun(line, Int32(glyphs.run), Int32(glyphs.start), Int32(glyphs.count), Float(m.a), Float(m.b), Float(m.c), Float(m.d), Float(m.tx), Float(m.ty), color)
            }
        }
        for _ in 0..<max(0, pushed) { try! canvas.popClip() }
    }

    private static func use(_ mode: LoomCGBlendMode, _ state: inout State, _ canvas: Canvas) {
        shade(nil, &state, canvas)
        let wanted: Int32 = mode == .copy || mode == .clear ? 1 : 0
        guard wanted != state.blend else { return }
        state.blend = wanted
        try! canvas.setBlend(wanted)
    }

    private static func use(_ paint: LoomDrawingPaint, _ state: inout State, _ canvas: Canvas) {
        use(paint.blendMode, &state, canvas)
        if state.blend == 0 { shade(paint.shadow, &state, canvas) }
    }

    private static func shade(_ shadow: LoomDrawingShadow?, _ state: inout State, _ canvas: Canvas) {
        if let shadow, let color = LoomVisualBacking.color(shadow.color), color.a > 0 {
            try! canvas.setShadow(Float(shadow.offset.width), Float(shadow.offset.height), Float(shadow.blur), color)
            state.shaded = true
        } else if state.shaded {
            try! canvas.setShadow(0, 0, 0, UWP.Color(a: 0, r: 0, g: 0, b: 0))
            state.shaded = false
        }
    }

    private static func drawPixels(_ pixels: [UInt8], _ image: LoomCoreImage, _ placed: CGAffineTransform, _ alpha: CGFloat, _ smooth: Bool, _ canvas: Canvas) {
        let m = pixelSpace(image).concatenating(placed)
        try! canvas.drawPixels(pixels, Int32(image.width), Int32(image.height), Int32(image.width * 4), Float(m.a), Float(m.b), Float(m.c), Float(m.d), Float(m.tx), Float(m.ty), Float(min(max(alpha, 0), 1)), smooth)
    }

    private static func pixelSpace(_ image: LoomCoreImage) -> CGAffineTransform {
        CGAffineTransform(a: 1 / CGFloat(image.width), b: 0, c: 0, d: -1 / CGFloat(image.height), tx: 0, ty: 1)
    }

    private static func image(_ drawn: LoomDrawingImage, _ flip: CGAffineTransform, _ state: inout State, _ canvas: Canvas, _ thread: LoomCompositionThread) {
        let placed = drawn.transform.concatenating(flip)
        guard let drawing = drawn.image.drawing else {
            guard let pixels = drawn.image.premultipliedBGRA() else { return }
            drawPixels(pixels, drawn.image, placed, drawn.alpha, drawn.interpolationQuality != .none, canvas)
            return
        }
        let frame = LoomMutablePath()
        frame.addRect(CGRect(x: 0, y: 0, width: 1, height: 1))
        try! canvas.pushClip(builder(frame, placed, thread), false)
        try! canvas.pushOpacity(Float(min(max(drawn.alpha, 0), 1)))
        let scaled = CGAffineTransform(scaleX: 1 / CGFloat(drawing.width), y: 1 / CGFloat(drawing.height))
        replay(drawing, scaled.concatenating(placed), &state, canvas, thread)
        try! canvas.popOpacity()
        try! canvas.popClip()
    }

    private static func mask(_ image: LoomCoreImage, _ placed: CGAffineTransform, _ canvas: Canvas, _ thread: LoomCompositionThread) {
        guard placed.a * placed.d - placed.b * placed.c != 0 else {
            try! canvas.pushClip(thread.graphics.createPathBuilder()!, false)
            return
        }
        try! canvas.beginMask(Int32(image.width), Int32(image.height))
        var state = State()
        if let drawing = image.drawing {
            replay(drawing, upright(drawing), &state, canvas, thread)
        } else if let pixels = image.premultipliedBGRA() {
            drawPixels(pixels, image, pixelSpace(image).inverted(), 1, false, canvas)
        }
        let m = pixelSpace(image).concatenating(placed)
        try! canvas.endMask(Float(m.a), Float(m.b), Float(m.c), Float(m.d), Float(m.tx), Float(m.ty))
    }

    private static func radial(_ drawn: LoomDrawingRadialGradient, _ flip: CGAffineTransform, _ canvas: Canvas, _ thread: LoomCompositionThread) {
        var inner = max(0, drawn.startRadius), outer = max(0, drawn.endRadius)
        var origin = drawn.startCenter, center = drawn.endCenter
        var before = drawn.options.contains(.drawsBeforeStartLocation), after = drawn.options.contains(.drawsAfterEndLocation)
        let reversed = inner > outer
        if reversed {
            swap(&inner, &outer)
            swap(&origin, &center)
            swap(&before, &after)
        }
        let m = drawn.transform.concatenating(flip)
        guard outer > 0, m.a * m.d - m.b * m.c != 0 else { return }
        let bounded = !after || (inner > 0 && !before)
        if bounded {
            let band = LoomMutablePath()
            if after {
                band.addRect(CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6))
            } else {
                band.addEllipse(in: CGRect(x: center.x - outer, y: center.y - outer, width: outer * 2, height: outer * 2))
            }
            if inner > 0, !before {
                band.addEllipse(in: CGRect(x: origin.x - inner, y: origin.y - inner, width: inner * 2, height: inner * 2))
            }
            try! canvas.pushClip(builder(band, m, thread), true)
        }
        var stops = Array(zip(drawn.gradient.colors, drawn.gradient.locations))
        if reversed { stops = stops.reversed().map { ($0.0, 1 - $0.1) } }
        addStops(stops.map { ($0.0, (inner + $0.1 * (outer - inner)) / outer) }, drawn.alpha, drawn.blendMode, canvas)
        try! canvas.fillRadialGradientIn(Float(center.x), Float(center.y), Float(outer), Float(origin.x), Float(origin.y), Float(m.a), Float(m.b), Float(m.c), Float(m.d), Float(m.tx), Float(m.ty))
        if bounded { try! canvas.popClip() }
    }

    private static func addStops(_ stops: [(LoomCGColor, CGFloat)], _ opacity: CGFloat, _ mode: LoomCGBlendMode, _ canvas: Canvas) {
        let alpha = min(max(opacity, 0), 1)
        for (color, location) in stops {
            guard var value = LoomVisualBacking.color(color) else { continue }
            value.a = mode == .clear ? 0 : UInt8((CGFloat(value.a) * alpha).rounded())
            try! canvas.addStop(Float(location), value)
        }
    }

    private static func color(_ paint: LoomDrawingPaint) -> UWP.Color? {
        if paint.blendMode == .clear { return UWP.Color(a: 0, r: 0, g: 0, b: 0) }
        guard let color = LoomVisualBacking.color(paint.color) else { return nil }
        let alpha = (CGFloat(color.a) * min(max(paint.alpha, 0), 1)).rounded()
        return UWP.Color(a: UInt8(alpha), r: color.r, g: color.g, b: color.b)
    }

    private static func stroke(_ path: LoomPath, _ stroke: LoomDrawingStroke, _ color: UWP.Color, _ flip: CGAffineTransform, _ canvas: Canvas, _ thread: LoomCompositionThread) {
        guard let scale = uniformScale(stroke.transform.concatenating(flip)) else {
            if let outline = outline(path, stroke, flip, thread) { try! canvas.fillPath(outline, false, color) }
            return
        }
        guard scale > 0, stroke.width > 0 else { return }
        let width = Float(stroke.width * scale)
        let cap = stroke.cap.rawValue, join = stroke.join.rawValue, miter = Float(stroke.miterLimit)
        let pattern = dashes(stroke.dashes)
        if pattern.isEmpty {
            try! canvas.strokePath(builder(path, flip, thread), color, width, cap, join, miter)
        } else {
            let phase = Float(phaseInPattern(stroke.dashPhase, pattern) * scale)
            try! canvas.strokeDashedPath(builder(path, flip, thread), color, width, cap, join, miter, pattern.map { Float($0 * scale) }, phase)
        }
    }

    private static func uniformScale(_ t: CGAffineTransform) -> CGFloat? {
        let turns = abs(t.a - t.d) < 1e-9 && abs(t.b + t.c) < 1e-9
        let mirrors = abs(t.a + t.d) < 1e-9 && abs(t.b - t.c) < 1e-9
        return turns || mirrors ? abs(t.a * t.d - t.b * t.c).squareRoot() : nil
    }

    private static func outline(_ path: LoomPath, _ stroke: LoomDrawingStroke, _ flip: CGAffineTransform, _ thread: LoomCompositionThread) -> PathBuilder? {
        let t = stroke.transform
        guard t.a * t.d - t.b * t.c != 0, stroke.width > 0 else { return nil }
        let cap = stroke.cap.rawValue, join = stroke.join.rawValue, miter = Float(stroke.miterLimit)
        let pattern = dashes(stroke.dashes)
        let widened = builder(path, t.inverted(), thread)
        if pattern.isEmpty {
            try! widened.widen(Float(stroke.width), cap, join, miter)
        } else {
            try! widened.widenDashed(Float(stroke.width), cap, join, miter, pattern.map { Float($0) }, Float(phaseInPattern(stroke.dashPhase, pattern)))
        }
        let outline = try! thread.graphics.createPathBuilder()!
        let back = t.concatenating(flip)
        let commands = try! widened.commands()
        func at(_ i: Int) -> (Float, Float) {
            let p = CGPoint(x: CGFloat(commands[i]), y: CGFloat(commands[i + 1])).applying(back)
            return (Float(p.x), Float(p.y))
        }
        var i = 0
        while i < commands.count {
            switch Int(commands[i]) {
            case 0:
                let p = at(i + 1)
                try! outline.moveTo(p.0, p.1)
                i += 3
            case 1:
                let p = at(i + 1)
                try! outline.lineTo(p.0, p.1)
                i += 3
            case 2:
                let c = at(i + 1), p = at(i + 3)
                try! outline.quadTo(c.0, c.1, p.0, p.1)
                i += 5
            case 3:
                let c1 = at(i + 1), c2 = at(i + 3), p = at(i + 5)
                try! outline.cubicTo(c1.0, c1.1, c2.0, c2.1, p.0, p.1)
                i += 7
            default:
                try! outline.close()
                i += 1
            }
        }
        return outline
    }

    private static func gradient(_ drawn: LoomDrawingGradient, _ width: CGFloat, _ height: CGFloat, _ flip: CGAffineTransform, _ canvas: Canvas, _ thread: LoomCompositionThread) {
        let start = drawn.start.applying(flip), end = drawn.end.applying(flip)
        let dx = end.x - start.x, dy = end.y - start.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return }
        let ux = dx / length, uy = dy / length
        let reach = 2 * (width + height + abs(start.x) + abs(start.y) + abs(end.x) + abs(end.y))
        let before = drawn.options.contains(.drawsBeforeStartLocation) ? reach : 0
        let after = drawn.options.contains(.drawsAfterEndLocation) ? reach : 0
        let banded = before == 0 || after == 0
        if banded {
            let a = CGPoint(x: start.x - ux * before, y: start.y - uy * before)
            let b = CGPoint(x: end.x + ux * after, y: end.y + uy * after)
            let nx = -uy * reach, ny = ux * reach
            let band = try! thread.graphics.createPathBuilder()!
            try! band.moveTo(Float(a.x + nx), Float(a.y + ny))
            try! band.lineTo(Float(b.x + nx), Float(b.y + ny))
            try! band.lineTo(Float(b.x - nx), Float(b.y - ny))
            try! band.lineTo(Float(a.x - nx), Float(a.y - ny))
            try! band.close()
            try! canvas.pushClip(band, false)
        }
        addStops(Array(zip(drawn.gradient.colors, drawn.gradient.locations)), drawn.alpha, drawn.blendMode, canvas)
        try! canvas.fillLinearGradient(Float(start.x), Float(start.y), Float(end.x), Float(end.y))
        if banded { try! canvas.popClip() }
    }

    private static func dashes(_ lengths: [CGFloat]) -> [CGFloat] {
        guard !lengths.isEmpty, lengths.allSatisfy({ $0 >= 0 }), lengths.contains(where: { $0 > 0 }) else { return [] }
        return lengths.count % 2 == 0 ? lengths : lengths + lengths
    }

    private static func phaseInPattern(_ phase: CGFloat, _ pattern: [CGFloat]) -> CGFloat {
        let total = pattern.reduce(0, +)
        let wrapped = phase.truncatingRemainder(dividingBy: total)
        return wrapped < 0 ? wrapped + total : wrapped
    }

    private static func clear(_ path: LoomPath, _ flip: CGAffineTransform, _ canvas: Canvas, _ thread: LoomCompositionThread) {
        let box = path.boundingBoxOfPath
        var square = true
        path.forEachElement { element in
            for p in element.points where !((p.x == box.minX || p.x == box.maxX) && (p.y == box.minY || p.y == box.maxY)) {
                square = false
            }
        }
        if square, flip.b == 0, flip.c == 0 {
            let area = box.applying(flip)
            try! canvas.clearRect(Float(area.minX), Float(area.minY), Float(area.width), Float(area.height))
            return
        }
        try! canvas.setBlend(1)
        try! canvas.fillPath(builder(path, flip, thread), false, UWP.Color(a: 0, r: 0, g: 0, b: 0))
        try! canvas.setBlend(0)
    }

    private static func builder(_ path: LoomPath, _ t: CGAffineTransform, _ thread: LoomCompositionThread) -> PathBuilder {
        let builder = try! thread.graphics.createPathBuilder()!
        path.forEachElement { element in
            let p = element.points
            func at(_ i: Int) -> (Float, Float) {
                let q = p[i].applying(t)
                return (Float(q.x), Float(q.y))
            }
            switch element.type {
            case .moveToPoint:
                let a = at(0)
                try! builder.moveTo(a.0, a.1)
            case .addLineToPoint:
                let a = at(0)
                try! builder.lineTo(a.0, a.1)
            case .addQuadCurveToPoint:
                let c = at(0), a = at(1)
                try! builder.quadTo(c.0, c.1, a.0, a.1)
            case .addCurveToPoint:
                let c1 = at(0), c2 = at(1), a = at(2)
                try! builder.cubicTo(c1.0, c1.1, c2.0, c2.1, a.0, a.1)
            case .closeSubpath:
                try! builder.close()
            }
        }
        return builder
    }
}
