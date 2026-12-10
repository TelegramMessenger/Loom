import Foundation
import LoomGeometry

public struct LoomDrawingPaint {
    public var color: LoomCGColor
    public var alpha: CGFloat
    public var blendMode: LoomCGBlendMode
    public var shadow: LoomDrawingShadow?
}

public struct LoomDrawingShadow {
    public var offset: CGSize
    public var blur: CGFloat
    public var color: LoomCGColor
}

public struct LoomDrawingImage {
    public var image: LoomCoreImage
    public var transform: CGAffineTransform
    public var alpha: CGFloat
    public var blendMode: LoomCGBlendMode
    public var interpolationQuality: LoomInterpolationQuality
}

public struct LoomDrawingRadialGradient {
    public var gradient: LoomGradient
    public var transform: CGAffineTransform
    public var startCenter: CGPoint
    public var startRadius: CGFloat
    public var endCenter: CGPoint
    public var endRadius: CGFloat
    public var options: LoomCGGradientDrawingOptions
    public var alpha: CGFloat
    public var blendMode: LoomCGBlendMode
}

public struct LoomDrawingStroke {
    public var transform: CGAffineTransform
    public var width: CGFloat
    public var cap: LoomCGLineCap
    public var join: LoomCGLineJoin
    public var miterLimit: CGFloat
    public var dashPhase: CGFloat
    public var dashes: [CGFloat]
}

public struct LoomDrawingGradient {
    public var gradient: LoomGradient
    public var start: CGPoint
    public var end: CGPoint
    public var options: LoomCGGradientDrawingOptions
    public var alpha: CGFloat
    public var blendMode: LoomCGBlendMode
}

public struct LoomDrawingGlyphs {
    public var line: AnyObject
    public var run: Int
    public var start: Int
    public var count: Int
    public var transform: CGAffineTransform
    public var paint: LoomDrawingPaint
}

public enum LoomDrawingCommand {
    case fill(LoomPath, LoomCGPathFillRule, LoomDrawingPaint)
    case stroke(LoomPath, LoomDrawingStroke, LoomDrawingPaint)
    case linearGradient(LoomDrawingGradient)
    case radialGradient(LoomDrawingRadialGradient)
    case image(LoomDrawingImage)
    case clipImage(LoomCoreImage, CGAffineTransform)
    case clip(LoomPath, LoomCGPathFillRule)
    case clipStroke(LoomPath, LoomDrawingStroke)
    case unclip(Int)
    case clear(LoomPath)
    case glyphs(LoomDrawingGlyphs)
    case beginLayer(alpha: CGFloat, blendMode: LoomCGBlendMode)
    case endLayer
}

public final class LoomDrawing {
    public let width: Int
    public let height: Int
    public let commands: [LoomDrawingCommand]

    init(width: Int, height: Int, commands: [LoomDrawingCommand]) {
        self.width = width
        self.height = height
        self.commands = commands
    }
}

public final class LoomGraphicsContext {
    private struct State {
        var ctm: CGAffineTransform
        var clipBox: CGRect
        var clips = 0
        var fill = LoomCGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        var stroke = LoomCGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        var alpha: CGFloat = 1
        var lineWidth: CGFloat = 1
        var cap: LoomCGLineCap = .butt
        var join: LoomCGLineJoin = .miter
        var miterLimit: CGFloat = 10
        var dashPhase: CGFloat = 0
        var dashes: [CGFloat] = []
        var blendMode: LoomCGBlendMode = .normal
        var antialias = true
        var shadow: LoomDrawingShadow?
        var interpolationQuality: LoomInterpolationQuality = .default
    }

    public let width: Int
    public let height: Int
    private var state: State
    private var saved: [State] = []
    private var layers: [(depth: Int, clips: Int)] = []
    private var clipStack: [LoomDrawingCommand] = []
    private var path = LoomMutablePath()
    private var pathStroke: LoomDrawingStroke?
    private var commands: [LoomDrawingCommand] = []
    private var allowsAntialiasing = true
    public var textMatrix = CGAffineTransform.identity

    public convenience init(width: Int, height: Int) {
        self.init(width: width, height: height, ctm: .identity)
    }

    public convenience init?(data: Never?, width: Int, height: Int, bitsPerComponent: Int, bytesPerRow: Int, space: LoomColorSpace, bitmapInfo: UInt32) {
        guard width > 0, height > 0 else { return nil }
        self.init(width: width, height: height)
    }

    init(width: Int, height: Int, ctm: CGAffineTransform) {
        self.width = width
        self.height = height
        state = State(ctm: ctm, clipBox: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
    }

    public var ctm: CGAffineTransform { state.ctm }

    public var boundingBoxOfClipPath: CGRect {
        guard !state.clipBox.isNull else { return .null }
        return state.clipBox.applying(state.ctm.inverted())
    }

    public func saveGState() {
        saved.append(state)
    }

    public func restoreGState() {
        if let layer = layers.last, saved.count <= layer.depth + 1 { return }
        guard let last = saved.popLast() else { return }
        if state.clips > last.clips {
            commands.append(.unclip(state.clips - last.clips))
            clipStack.removeLast(state.clips - last.clips)
        }
        state = last
    }

    public func beginTransparencyLayer(auxiliaryInfo: NSDictionary?) {
        commands.append(.beginLayer(alpha: state.alpha, blendMode: state.blendMode))
        layers.append((saved.count, state.clips))
        saved.append(state)
        state.alpha = 1
        state.blendMode = .normal
    }

    public func endTransparencyLayer() {
        guard let layer = layers.popLast() else { return }
        restoreGState()
        let kept = state.clips - layer.clips
        if kept > 0 { commands.append(.unclip(kept)) }
        commands.append(.endLayer)
        if kept > 0 { commands.append(contentsOf: clipStack.suffix(kept)) }
    }

    public func translateBy(x: CGFloat, y: CGFloat) {
        state.ctm = state.ctm.translatedBy(x: x, y: y)
    }

    public func scaleBy(x: CGFloat, y: CGFloat) {
        state.ctm = state.ctm.scaledBy(x: x, y: y)
    }

    public func rotate(by angle: CGFloat) {
        state.ctm = state.ctm.rotated(by: angle)
    }

    public func concatenate(_ transform: CGAffineTransform) {
        state.ctm = transform.concatenating(state.ctm)
    }

    public func setFillColor(_ color: LoomCGColor) {
        state.fill = color
    }

    public func setStrokeColor(_ color: LoomCGColor) {
        state.stroke = color
    }

    public func setAlpha(_ alpha: CGFloat) {
        state.alpha = alpha
    }

    public func setLineWidth(_ width: CGFloat) {
        state.lineWidth = width
    }

    public func setLineCap(_ cap: LoomCGLineCap) {
        state.cap = cap
    }

    public func setLineJoin(_ join: LoomCGLineJoin) {
        state.join = join
    }

    public func setMiterLimit(_ limit: CGFloat) {
        state.miterLimit = limit
    }

    public func setLineDash(phase: CGFloat, lengths: [CGFloat]) {
        state.dashPhase = phase
        state.dashes = lengths
    }

    public func setBlendMode(_ mode: LoomCGBlendMode) {
        state.blendMode = mode
    }

    public func setShouldAntialias(_ antialias: Bool) {
        state.antialias = antialias
    }

    public func setAllowsAntialiasing(_ allows: Bool) {
        allowsAntialiasing = allows
    }

    public var textPosition: CGPoint {
        get { CGPoint(x: textMatrix.tx, y: textMatrix.ty) }
        set {
            textMatrix.tx = newValue.x
            textMatrix.ty = newValue.y
        }
    }

    public func setShouldSmoothFonts(_ shouldSmoothFonts: Bool) {}

    public func setAllowsFontSmoothing(_ allowsFontSmoothing: Bool) {}

    public func setShouldSubpixelPositionFonts(_ shouldSubpixelPositionFonts: Bool) {}

    public func setAllowsFontSubpixelPositioning(_ allowsFontSubpixelPositioning: Bool) {}

    public func setShouldSubpixelQuantizeFonts(_ shouldSubpixelQuantizeFonts: Bool) {}

    public func setAllowsFontSubpixelQuantization(_ allowsFontSubpixelQuantization: Bool) {}

    package func drawGlyphs(of line: AnyObject, run: Int, start: Int, count: Int, color: LoomCGColor?) {
        let glyphSpace = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 0)
        let transform = glyphSpace.concatenating(textMatrix).concatenating(state.ctm)
        commands.append(.glyphs(LoomDrawingGlyphs(line: line, run: run, start: start, count: count, transform: transform, paint: paint(color ?? state.fill))))
    }

    public func beginPath() {
        consumePath()
    }

    public var isPathEmpty: Bool { path.isEmpty }

    public var currentPointOfPath: CGPoint {
        path.isEmpty ? .zero : path.currentPoint.applying(state.ctm.inverted())
    }

    public var boundingBoxOfPath: CGRect {
        var inverse = state.ctm.inverted()
        let box = path.copy(using: &inverse)?.boundingBoxOfPath ?? .null
        guard let pathStroke, !box.isNull else { return box }
        return box.insetBy(dx: -pathStroke.width / 2, dy: -pathStroke.width / 2)
    }

    public func replacePathWithStrokedPath() {
        guard !path.isEmpty else { return }
        pathStroke = stroke(state.lineWidth)
    }

    public func move(to point: CGPoint) {
        path.move(to: point, transform: state.ctm)
    }

    public func addLine(to point: CGPoint) {
        path.addLine(to: point, transform: state.ctm)
    }

    public func addLines(between points: [CGPoint]) {
        path.addLines(between: points, transform: state.ctm)
    }

    public func addQuadCurve(to end: CGPoint, control: CGPoint) {
        path.addQuadCurve(to: end, control: control, transform: state.ctm)
    }

    public func addCurve(to end: CGPoint, control1: CGPoint, control2: CGPoint) {
        path.addCurve(to: end, control1: control1, control2: control2, transform: state.ctm)
    }

    public func addArc(center: CGPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool) {
        path.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: clockwise, transform: state.ctm)
    }

    public func addArc(tangent1End: CGPoint, tangent2End: CGPoint, radius: CGFloat) {
        path.addArc(tangent1End: tangent1End, tangent2End: tangent2End, radius: radius, transform: state.ctm)
    }

    public func addRect(_ rect: CGRect) {
        path.addRect(rect, transform: state.ctm)
    }

    public func addRects(_ rects: [CGRect]) {
        path.addRects(rects, transform: state.ctm)
    }

    public func addEllipse(in rect: CGRect) {
        path.addEllipse(in: rect, transform: state.ctm)
    }

    public func addPath(_ added: LoomPath) {
        path.addPath(added, transform: state.ctm)
    }

    public func closePath() {
        path.closeSubpath()
    }

    public func fillPath(using rule: LoomCGPathFillRule = .winding) {
        if !path.isEmpty {
            if let pathStroke {
                commands.append(.stroke(path, pathStroke, paint(state.fill)))
            } else {
                commands.append(.fill(path, rule, paint(state.fill)))
            }
        }
        consumePath()
    }

    public func strokePath() {
        if !path.isEmpty { commands.append(.stroke(path, stroke(state.lineWidth), paint(state.stroke))) }
        consumePath()
    }

    public func clip(using rule: LoomCGPathFillRule = .winding) {
        guard !path.isEmpty else { return }
        var box = path.boundingBoxOfPath
        if let pathStroke {
            let reach = pathStroke.width / 2 * Self.scale(of: pathStroke.transform)
            box = box.insetBy(dx: -reach, dy: -reach)
            record(clip: .clipStroke(path, pathStroke))
        } else {
            record(clip: .clip(path, rule))
        }
        state.clipBox = state.clipBox.intersection(box)
        state.clips += 1
        consumePath()
    }

    public func drawLinearGradient(_ gradient: LoomGradient, start: CGPoint, end: CGPoint, options: LoomCGGradientDrawingOptions) {
        let m = state.ctm
        var dx = end.x - start.x, dy = end.y - start.y
        if dx == 0 && dy == 0 { dx = 1e-6 }
        let length = dx * dx + dy * dy
        let determinant = m.a * m.d - m.b * m.c
        guard determinant != 0 else { return }
        let gx = (m.d * dx - m.b * dy) / determinant / length
        let gy = (-m.c * dx + m.a * dy) / determinant / length
        let g2 = gx * gx + gy * gy
        let from = start.applying(m)
        let to = CGPoint(x: from.x + gx / g2, y: from.y + gy / g2)
        commands.append(.linearGradient(LoomDrawingGradient(gradient: gradient, start: from, end: to, options: options, alpha: state.alpha, blendMode: state.blendMode)))
    }

    public func clip(to rect: CGRect) {
        clip(to: [rect])
    }

    public func clip(to rects: [CGRect]) {
        let clip = LoomMutablePath()
        clip.addRects(rects, transform: state.ctm)
        state.clipBox = state.clipBox.intersection(clip.boundingBoxOfPath)
        state.clips += 1
        record(clip: .clip(clip, .winding))
        consumePath()
    }

    public func fill(_ rect: CGRect) {
        fill([rect])
    }

    public func fill(_ rects: [CGRect]) {
        let shape = LoomMutablePath()
        shape.addRects(rects, transform: state.ctm)
        commands.append(.fill(shape, .winding, paint(state.fill)))
        consumePath()
    }

    public func fillEllipse(in rect: CGRect) {
        let shape = LoomMutablePath()
        shape.addEllipse(in: rect, transform: state.ctm)
        commands.append(.fill(shape, .winding, paint(state.fill)))
        consumePath()
    }

    public func stroke(_ rect: CGRect) {
        stroke(rect, width: state.lineWidth)
    }

    public func stroke(_ rect: CGRect, width: CGFloat) {
        let shape = LoomMutablePath()
        shape.addRect(rect, transform: state.ctm)
        commands.append(.stroke(shape, stroke(width), paint(state.stroke)))
        consumePath()
    }

    public func strokeEllipse(in rect: CGRect) {
        let shape = LoomMutablePath()
        shape.addEllipse(in: rect, transform: state.ctm)
        commands.append(.stroke(shape, stroke(state.lineWidth), paint(state.stroke)))
        consumePath()
    }

    public func strokeLineSegments(between points: [CGPoint]) {
        let shape = LoomMutablePath()
        var index = 0
        while index + 1 < points.count {
            shape.move(to: points[index], transform: state.ctm)
            shape.addLine(to: points[index + 1], transform: state.ctm)
            index += 2
        }
        commands.append(.stroke(shape, stroke(state.lineWidth), paint(state.stroke)))
        consumePath()
    }

    public var interpolationQuality: LoomInterpolationQuality {
        get { state.interpolationQuality }
        set { state.interpolationQuality = newValue }
    }

    public func setShadow(offset: CGSize, blur: CGFloat, color: LoomCGColor?) {
        state.shadow = color.map { LoomDrawingShadow(offset: offset, blur: blur, color: $0) }
    }

    public func draw(_ image: LoomCoreImage, in rect: CGRect) {
        commands.append(.image(LoomDrawingImage(image: image, transform: placing(rect), alpha: state.alpha, blendMode: state.blendMode, interpolationQuality: state.interpolationQuality)))
    }

    public func clip(to rect: CGRect, mask: LoomCoreImage) {
        let box = LoomMutablePath()
        box.addRect(rect, transform: state.ctm)
        state.clipBox = state.clipBox.intersection(box.boundingBoxOfPath)
        state.clips += 1
        record(clip: .clipImage(mask, placing(rect)))
        consumePath()
    }

    func clip(toDeviceMask mask: LoomCoreImage) {
        state.clips += 1
        record(clip: .clipImage(mask, CGAffineTransform(scaleX: CGFloat(width), y: CGFloat(height))))
    }

    public func drawRadialGradient(_ gradient: LoomGradient, startCenter: CGPoint, startRadius: CGFloat, endCenter: CGPoint, endRadius: CGFloat, options: LoomCGGradientDrawingOptions) {
        commands.append(.radialGradient(LoomDrawingRadialGradient(gradient: gradient, transform: state.ctm, startCenter: startCenter, startRadius: startRadius, endCenter: endCenter, endRadius: endRadius, options: options, alpha: state.alpha, blendMode: state.blendMode)))
    }

    public func makeImage() -> LoomCoreImage? {
        LoomCoreImage(drawing: drawing())
    }

    private func placing(_ rect: CGRect) -> CGAffineTransform {
        CGAffineTransform(a: rect.width, b: 0, c: 0, d: rect.height, tx: rect.minX, ty: rect.minY).concatenating(state.ctm)
    }

    public func clear(_ rect: CGRect) {
        let shape = LoomMutablePath()
        shape.addRect(rect, transform: state.ctm)
        commands.append(.clear(shape))
        consumePath()
    }

    func drawing() -> LoomDrawing {
        LoomDrawing(width: width, height: height, commands: commands)
    }

    private func record(clip: LoomDrawingCommand) {
        commands.append(clip)
        clipStack.append(clip)
    }

    private func consumePath() {
        path = LoomMutablePath()
        pathStroke = nil
    }

    private static func scale(of t: CGAffineTransform) -> CGFloat {
        abs(t.a * t.d - t.b * t.c).squareRoot()
    }

    private func paint(_ color: LoomCGColor) -> LoomDrawingPaint {
        LoomDrawingPaint(color: color, alpha: state.alpha, blendMode: state.blendMode, shadow: state.shadow)
    }

    private func stroke(_ width: CGFloat) -> LoomDrawingStroke {
        LoomDrawingStroke(transform: state.ctm, width: width, cap: state.cap, join: state.join, miterLimit: state.miterLimit, dashPhase: state.dashPhase, dashes: state.dashes)
    }
}
