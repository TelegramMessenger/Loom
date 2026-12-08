import Foundation
import LoomGeometry
import LoomGraphics
import LoomUICore
import UWP

enum LoomDrawingReplay {
    static func draw(_ drawing: LoomDrawing, into canvas: Canvas, _ thread: LoomCompositionThread) {
        let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(drawing.height))
        try! canvas.begin(Float(drawing.width), Float(drawing.height), 1)
        var blend: Int32 = 0
        var composites: [LoomCGBlendMode] = []
        func use(_ mode: LoomCGBlendMode) {
            let wanted: Int32 = mode == .copy || mode == .clear ? 1 : 0
            guard wanted != blend else { return }
            blend = wanted
            try! canvas.setBlend(wanted)
        }
        for command in drawing.commands {
            switch command {
            case let .fill(path, rule, paint):
                guard let color = color(paint) else { continue }
                use(paint.blendMode)
                try! canvas.fillPath(builder(path, flip, thread), rule == .evenOdd, color)
            case let .stroke(path, stroke, paint):
                guard let color = color(paint) else { continue }
                use(paint.blendMode)
                self.stroke(path, stroke, color, flip, canvas, thread)
            case let .linearGradient(gradient):
                use(gradient.blendMode)
                self.gradient(gradient, CGFloat(drawing.width), CGFloat(drawing.height), flip, canvas, thread)
            case let .clip(path, rule):
                try! canvas.pushClip(builder(path, flip, thread), rule == .evenOdd)
            case let .clipStroke(path, stroke):
                if let outline = outline(path, stroke, flip, thread) { try! canvas.pushClip(outline, false) }
            case let .unclip(count):
                for _ in 0..<count { try! canvas.popClip() }
            case let .clear(path):
                clear(path, flip, canvas, thread)
                if blend != 0 { try! canvas.setBlend(blend) }
            case let .beginLayer(alpha, mode):
                composites.append(mode)
                try! canvas.pushOpacity(Float(min(max(alpha, 0), 1)))
            case .endLayer:
                guard let mode = composites.popLast() else { continue }
                use(mode)
                try! canvas.popOpacity()
            case let .glyphs(glyphs):
                guard let line = glyphs.line as? TextLine, let color = color(glyphs.paint) else { continue }
                use(glyphs.paint.blendMode)
                let m = glyphs.transform.concatenating(flip)
                try! canvas.drawRun(line, Int32(glyphs.run), Int32(glyphs.start), Int32(glyphs.count), Float(m.a), Float(m.b), Float(m.c), Float(m.d), Float(m.tx), Float(m.ty), color)
            }
        }
        try! canvas.end()
    }

    private static func color(_ paint: LoomDrawingPaint) -> UWP.Color? {
        if paint.blendMode == .clear { return UWP.Color(a: 0, r: 0, g: 0, b: 0) }
        guard let color = LoomVisualBacking.color(paint.color) else { return nil }
        let alpha = (CGFloat(color.a) * min(max(paint.alpha, 0), 1)).rounded()
        return UWP.Color(a: UInt8(alpha), r: color.r, g: color.g, b: color.b)
    }

    private static func stroke(_ path: LoomPath, _ stroke: LoomDrawingStroke, _ color: UWP.Color, _ flip: CGAffineTransform, _ canvas: Canvas, _ thread: LoomCompositionThread) {
        let t = stroke.transform
        guard let scale = uniformScale(t) else {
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
        let alpha = min(max(drawn.alpha, 0), 1)
        let clear = drawn.blendMode == .clear
        for (color, location) in zip(drawn.gradient.colors, drawn.gradient.locations) {
            guard var value = LoomVisualBacking.color(color) else { continue }
            value.a = clear ? 0 : UInt8((CGFloat(value.a) * alpha).rounded())
            try! canvas.addStop(Float(location), value)
        }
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
        if square {
            try! canvas.clearRect(Float(box.minX), Float(flip.ty - box.maxY), Float(box.width), Float(box.height))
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
