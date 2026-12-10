#if !canImport(QuartzCore)
import Foundation
import LoomGeometry

extension LoomCoreLayer {
    public func render(in ctx: LoomGraphicsContext) {
        prepareToRender()
        ctx.saveGState()
        renderBody(in: ctx)
        ctx.restoreGState()
    }

    private func renderBelow(_ parent: LoomCoreLayer, in ctx: LoomGraphicsContext) {
        guard !isHidden, opacity > 0 else { return }
        let matrix = layerGeometry.matrix(under: parent.layerGeometry)
        guard isDoubleSided || matrix.inverted().m33 > 0 else { return }
        ctx.saveGState()
        ctx.concatenate(Self.flat(matrix))
        renderBody(in: ctx)
        ctx.restoreGState()
    }

    private static func flat(_ m: LoomTransform3D) -> CGAffineTransform {
        CGAffineTransform(a: m.m11, b: m.m12, c: m.m21, d: m.m22, tx: m.m41, ty: m.m42)
    }

    private func renderBody(in ctx: LoomGraphicsContext) {
        if let mask {
            let stencil = LoomGraphicsContext(width: ctx.width, height: ctx.height, ctm: ctx.ctm)
            mask.renderBelow(self, in: stencil)
            ctx.clip(toDeviceMask: LoomCoreImage(drawing: stencil.drawing()))
        }
        let grouped = opacity < 1
        if grouped {
            ctx.setAlpha(CGFloat(opacity))
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        let outline = outlined(bounds, radius: cornerRadius)
        renderShadow(outline, in: ctx)
        ctx.saveGState()
        if masksToBounds {
            ctx.addPath(outline)
            ctx.clip()
        }
        if let backgroundColor {
            ctx.setFillColor(backgroundColor)
            ctx.addPath(outline)
            ctx.fillPath()
        }
        if let gradient = self as? LoomCoreGradientLayer { gradient.renderGradient(outline, in: ctx) }
        if let image = contents as? LoomCoreImage {
            render(image, in: ctx)
        } else if let drawing = contents as? LoomDrawing {
            render(LoomCoreImage(drawing: drawing), in: ctx)
        }
        if let shape = self as? LoomCoreShapeLayer { shape.renderShape(in: ctx) }
        renderSublayers(in: ctx)
        ctx.restoreGState()
        if borderWidth > 0, let borderColor {
            ctx.setStrokeColor(borderColor)
            ctx.setLineWidth(borderWidth)
            ctx.addPath(outlined(bounds.insetBy(dx: borderWidth / 2, dy: borderWidth / 2), radius: max(0, cornerRadius - borderWidth / 2)))
            ctx.strokePath()
        }
        if grouped { ctx.endTransparencyLayer() }
    }

    private func renderSublayers(in ctx: LoomGraphicsContext) {
        let ordered = (sublayers ?? []).enumerated().sorted { a, b in
            a.element.zPosition == b.element.zPosition ? a.offset < b.offset : a.element.zPosition < b.element.zPosition
        }
        guard let replicator = self as? LoomCoreReplicatorLayer else {
            for (_, sublayer) in ordered { sublayer.renderBelow(self, in: ctx) }
            return
        }
        let anchor = layerGeometry.anchor
        let step = Self.flat(replicator.instanceTransform
            .translatedBy(x: -anchor.x, y: -anchor.y, z: 0)
            .concatenating(LoomTransform3D(translationX: anchor.x, y: anchor.y, z: 0)))
        ctx.saveGState()
        for _ in 0..<max(0, replicator.instanceCount) {
            for (_, sublayer) in ordered { sublayer.renderBelow(self, in: ctx) }
            ctx.concatenate(step)
        }
        ctx.restoreGState()
    }

    private func outlined(_ rect: CGRect, radius: CGFloat) -> LoomPath {
        let path = LoomMutablePath()
        let r = min(max(radius, 0), min(rect.width, rect.height) / 2)
        guard r > 0 else {
            path.addRect(rect)
            return path
        }
        func corner(_ mask: LoomCACornerMask) -> CGFloat { maskedCorners.contains(mask) ? r : 0 }
        func turn(_ x: CGFloat, _ y: CGFloat, _ toX: CGFloat, _ toY: CGFloat, _ radius: CGFloat) {
            if radius > 0 { path.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: toX, y: toY), radius: radius) }
        }
        let a = corner(.layerMinXMinYCorner), b = corner(.layerMaxXMinYCorner), c = corner(.layerMaxXMaxYCorner), d = corner(.layerMinXMaxYCorner)
        path.move(to: CGPoint(x: rect.minX + a, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - b, y: rect.minY))
        turn(rect.maxX, rect.minY, rect.maxX, rect.minY + b, b)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - c))
        turn(rect.maxX, rect.maxY, rect.maxX - c, rect.maxY, c)
        path.addLine(to: CGPoint(x: rect.minX + d, y: rect.maxY))
        turn(rect.minX, rect.maxY, rect.minX, rect.maxY - d, d)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + a))
        turn(rect.minX, rect.minY, rect.minX + a, rect.minY, a)
        path.closeSubpath()
        return path
    }

    private func renderShadow(_ outline: LoomPath, in ctx: LoomGraphicsContext) {
        guard shadowOpacity > 0, let shadowColor, let color = shadowColor.copy(alpha: shadowColor.alpha * CGFloat(shadowOpacity)) else { return }
        let fill: LoomCGColor
        let cast: LoomPath
        if let shadowPath {
            fill = color
            cast = shadowPath
        } else if let backgroundColor, backgroundColor.alpha > 0 {
            fill = backgroundColor
            cast = outline
        } else {
            return
        }
        let m = ctx.ctm
        let offset = CGSize(width: shadowOffset.width * m.a + shadowOffset.height * m.c, height: shadowOffset.width * m.b + shadowOffset.height * m.d)
        ctx.saveGState()
        ctx.setShadow(offset: offset, blur: shadowRadius * 2 * abs(m.a * m.d - m.b * m.c).squareRoot(), color: color)
        ctx.setFillColor(fill)
        ctx.addPath(cast)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func render(_ image: LoomCoreImage, in ctx: LoomGraphicsContext) {
        let source = contentsRect
        let size = CGSize(width: CGFloat(image.width) * source.width / contentsScale, height: CGFloat(image.height) * source.height / contentsScale)
        guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let flipped = contentsAreFlipped()
        let target = placed(size, flipped: flipped)
        let center = contentsCenter
        if center == CGRect(x: 0, y: 0, width: 1, height: 1) {
            render(image, part: source, in: target, flipped: flipped, ctx)
            return
        }
        for x in Span.three(center.minX, center.width, natural: size.width, at: target.minX, over: target.width) {
            for y in Span.three(center.minY, center.height, natural: size.height, at: target.minY, over: target.height) {
                let part = CGRect(x: source.minX + x.from * source.width, y: source.minY + y.from * source.height, width: x.size * source.width, height: y.size * source.height)
                render(image, part: part, in: CGRect(x: x.start, y: y.start, width: x.length, height: y.length), flipped: flipped, ctx)
            }
        }
    }

    private struct Span {
        let from: CGFloat
        let size: CGFloat
        let start: CGFloat
        let length: CGFloat

        static func three(_ low: CGFloat, _ middle: CGFloat, natural: CGFloat, at start: CGFloat, over full: CGFloat) -> [Span] {
            let high = max(0, 1 - low - middle)
            let edges = (low + high) * natural
            let fit = edges > full ? full / edges : 1
            let lead = low * natural * fit, trail = high * natural * fit
            return [
                Span(from: 0, size: low, start: start, length: lead),
                Span(from: low, size: middle, start: start + lead, length: full - lead - trail),
                Span(from: low + middle, size: high, start: start + full - trail, length: trail),
            ].filter { $0.size > 0 && $0.length > 0 }
        }
    }

    private func render(_ image: LoomCoreImage, part: CGRect, in target: CGRect, flipped: Bool, _ ctx: LoomGraphicsContext) {
        guard part.width > 0, part.height > 0 else { return }
        ctx.saveGState()
        ctx.clip(to: target)
        let width = target.width / part.width, height = target.height / part.height
        let full = CGRect(x: target.minX - part.minX * width, y: target.minY - part.minY * height, width: width, height: height)
        if flipped {
            ctx.translateBy(x: 0, y: full.minY + full.maxY)
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.draw(image, in: full)
        ctx.restoreGState()
    }

    private func placed(_ size: CGSize, flipped: Bool) -> CGRect {
        let gravity = contentsGravity
        if gravity == .resize { return bounds }
        var fitted = size
        if gravity == .resizeAspect || gravity == .resizeAspectFill {
            let x = bounds.width / size.width, y = bounds.height / size.height
            let scale = gravity == .resizeAspect ? min(x, y) : max(x, y)
            fitted = CGSize(width: size.width * scale, height: size.height * scale)
        }
        var origin = CGPoint(x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2)
        if gravity == .left || gravity == .topLeft || gravity == .bottomLeft { origin.x = bounds.minX }
        if gravity == .right || gravity == .topRight || gravity == .bottomRight { origin.x = bounds.maxX - fitted.width }
        let low = bounds.minY, high = bounds.maxY - fitted.height
        if gravity == .top || gravity == .topLeft || gravity == .topRight { origin.y = flipped ? low : high }
        if gravity == .bottom || gravity == .bottomLeft || gravity == .bottomRight { origin.y = flipped ? high : low }
        return CGRect(origin: origin, size: fitted)
    }
}

extension LoomCoreShapeLayer {
    fileprivate func renderShape(in ctx: LoomGraphicsContext) {
        guard let path else { return }
        if let fillColor {
            ctx.setFillColor(fillColor)
            ctx.addPath(path)
            ctx.fillPath(using: fillRule == .evenOdd ? .evenOdd : .winding)
        }
        guard let strokeColor, lineWidth > 0, strokeEnd > strokeStart else { return }
        ctx.setStrokeColor(strokeColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(lineCap == .round ? .round : lineCap == .square ? .square : .butt)
        ctx.setLineJoin(lineJoin == .round ? .round : lineJoin == .bevel ? .bevel : .miter)
        ctx.setMiterLimit(miterLimit)
        ctx.setLineDash(phase: lineDashPhase, lengths: lineDashPattern?.map { CGFloat($0.doubleValue) } ?? [])
        ctx.addPath(strokeStart <= 0 && strokeEnd >= 1 ? path : path.trimmed(from: strokeStart, to: strokeEnd))
        ctx.strokePath()
    }
}

extension LoomCoreGradientLayer {
    fileprivate func renderGradient(_ outline: LoomPath, in ctx: LoomGraphicsContext) {
        guard let colors = colors?.compactMap({ $0 as? LoomCGColor }), !colors.isEmpty,
              let gradient = LoomGradient(colorsSpace: nil, colors: colors, locations: locations?.map { CGFloat($0.doubleValue) }) else { return }
        func point(_ unit: CGPoint) -> CGPoint { CGPoint(x: bounds.minX + unit.x * bounds.width, y: bounds.minY + unit.y * bounds.height) }
        let options: LoomCGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        ctx.saveGState()
        ctx.addPath(outline)
        ctx.clip()
        if type == .radial {
            let center = point(startPoint)
            let width = abs(endPoint.x - startPoint.x) * bounds.width, height = abs(endPoint.y - startPoint.y) * bounds.height
            if width > 0, height > 0 {
                ctx.translateBy(x: center.x, y: center.y)
                ctx.scaleBy(x: width, y: height)
                ctx.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: options)
            }
        } else {
            ctx.drawLinearGradient(gradient, start: point(startPoint), end: point(endPoint), options: options)
        }
        ctx.restoreGState()
    }
}
#endif
