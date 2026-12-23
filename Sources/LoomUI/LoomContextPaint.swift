import AppKit

public struct LoomContextText {
    private enum Storage {
        case point(LoomCoreTextBackend.Label, CGPoint)
        case rect(LoomCoreTextBackend.Label, CGRect)
        case layout(AnyObject, CGPoint)
        case glyphs(NSLayoutManager, NSTextContainer, CGPoint)
    }

    private let storage: Storage
    private var calibrated = false

    public init(_ text: LoomCoreTextBackend.Label, at point: CGPoint) {
        storage = .point(text, point)
    }

    public init(_ text: LoomCoreTextBackend.Label, in rect: CGRect) {
        storage = .rect(text, rect)
    }

    @available(macOS 12, *)
    public init(_ manager: NSTextLayoutManager, at point: CGPoint) {
        storage = .layout(manager, point)
    }

    public init(_ layoutManager: NSLayoutManager, container: NSTextContainer, at point: CGPoint) {
        storage = .glyphs(layoutManager, container, point)
    }

    public func calibrated(_ enabled: Bool = true) -> LoomContextText {
        var copy = self
        copy.calibrated = enabled
        return copy
    }

    func draw(in context: CGContext, dirtyRect: CGRect) {
        guard calibrated else { return drawText(in: context, dirtyRect: dirtyRect) }
        let smooths = hypot(context.ctm.a, context.ctm.b) <= 1
        context.saveGState()
        context.setAllowsFontSubpixelPositioning(true)
        context.setShouldSubpixelPositionFonts(true)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(smooths)
        context.setShouldSmoothFonts(smooths)
        drawText(in: context, dirtyRect: dirtyRect)
        context.restoreGState()
    }

    private func drawText(in context: CGContext, dirtyRect: CGRect) {
        switch storage {
        case let .point(text, point):
            text.draw(at: point)
        case let .rect(text, rect):
            text.draw(in: rect)
        case let .layout(storage, origin):
            guard #available(macOS 12, *), let manager = storage as? NSTextLayoutManager else { return }
            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y)
            manager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
                fragment.draw(at: fragment.layoutFragmentFrame.origin, in: context)
                return true
            }
            context.restoreGState()
        case let .glyphs(manager, container, origin):
            let visible = dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y)
            let glyphs = manager.glyphRange(forBoundingRect: visible, in: container)
            guard glyphs.length > 0 else { return }
            manager.drawBackground(forGlyphRange: glyphs, at: origin)
            manager.drawGlyphs(forGlyphRange: glyphs, at: origin)
        }
    }
}

public typealias LoomContextPaint = LoomPaintPlan<LoomContextCanvas>

public struct LoomContextCanvas: LoomPaintCanvas {
    public enum Shape {
        case rect(CGRect)
        case ellipse(CGRect)
        case path(CGPath)
        case bezier(NSBezierPath)

        fileprivate func addClip(in context: CGContext) {
            switch self {
            case let .rect(rect): context.clip(to: rect)
            case let .ellipse(rect):
                context.addEllipse(in: rect)
                context.clip()
            case let .path(path):
                context.addPath(path)
                context.clip()
            case let .bezier(path): path.addClip()
            }
        }

        fileprivate func fill(in context: CGContext) {
            switch self {
            case let .rect(rect): context.fill(rect)
            case let .ellipse(rect): context.fillEllipse(in: rect)
            case let .path(path):
                context.addPath(path)
                context.fillPath()
            case let .bezier(path): path.fill()
            }
        }

        fileprivate func stroke(in context: CGContext, width: CGFloat) {
            switch self {
            case let .rect(rect): context.stroke(rect)
            case let .ellipse(rect): context.strokeEllipse(in: rect)
            case let .path(path):
                context.addPath(path)
                context.strokePath()
            case let .bezier(path):
                path.lineWidth = width
                path.stroke()
            }
        }
    }

    public enum Color {
        case appKit(NSColor)
        case coreGraphics(CGColor)

        fileprivate func setFill(in context: CGContext) {
            switch self {
            case let .appKit(color): color.setFill()
            case let .coreGraphics(color): context.setFillColor(color)
            }
        }

        fileprivate func setStroke(in context: CGContext) {
            switch self {
            case let .appKit(color): color.setStroke()
            case let .coreGraphics(color): context.setStrokeColor(color)
            }
        }
    }

    let context: CGContext

    public func save() { context.saveGState() }
    public func restore() { context.restoreGState() }
    public func translate(x: CGFloat, y: CGFloat) { context.translateBy(x: x, y: y) }
    public func scale(x: CGFloat, y: CGFloat) { context.scaleBy(x: x, y: y) }
    public func concatenate(_ transform: CGAffineTransform) { context.concatenate(transform) }
    public func clip(to shape: Shape) { shape.addClip(in: context) }
    public func clip(to rect: CGRect, mask: CGImage) { context.clip(to: rect, mask: mask) }
    public func setFill(_ color: Color) { color.setFill(in: context) }
    public func setStroke(_ color: Color) { color.setStroke(in: context) }
    public func setLine(width: CGFloat) { context.setLineWidth(width) }
    public func setLine(cap: CGLineCap) { context.setLineCap(cap) }
    public func setLine(join: CGLineJoin) { context.setLineJoin(join) }
    public func setLine(dash: [CGFloat]) { context.setLineDash(phase: 0, lengths: dash) }
    public func fill(_ shape: Shape) { shape.fill(in: context) }
    public func fill(rect: CGRect) { context.fill(rect) }
    public func stroke(_ shape: Shape, width: CGFloat) { shape.stroke(in: context, width: width) }
    public func draw(text: LoomContextText, dirtyRect: CGRect) { text.draw(in: context, dirtyRect: dirtyRect) }
    public func draw(ink: LoomContextInk, dirtyRect: CGRect) { ink.draw(in: context, dirtyRect: dirtyRect) }
}

extension LoomPaintPlan where Canvas == LoomContextCanvas {
    @discardableResult
    public func draw(in context: CGContext, dirtyRect: CGRect) -> Bool {
        LoomContextInk.drawing(in: context, flipped: nil) { replay(on: LoomContextCanvas(context: context), dirtyRect: dirtyRect) }
    }

    @discardableResult
    public func draw(in context: CGContext, dirtyRect: CGRect, flipped: Bool) -> Bool {
        LoomContextInk.drawing(in: context, flipped: flipped) { replay(on: LoomContextCanvas(context: context), dirtyRect: dirtyRect) }
    }
}
