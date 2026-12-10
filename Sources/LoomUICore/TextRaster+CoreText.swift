#if canImport(CoreText)
import LoomPlatform
import CoreText
import LoomCore
import LoomGeometry

extension TextBox {
    package func runInk(_ attributes: NSDictionary) -> LoomCGColor? {
        if let colors = inkColors, let i = attributes[TextBox.inkKey.rawValue as NSString] as? Int, i < colors.count { return colors[i] }
        guard let value = attributes[NSAttributedString.Key.foregroundColor.rawValue as NSString] ?? attributes[kCTForegroundColorAttributeName as NSString] else { return nil }
        if let value = value as? LoomColor { return value.cgColor }
        if CFGetTypeID(value as CFTypeRef) == LoomCGColor.typeID { return (value as! LoomCGColor) }
        return nil
    }

    package static func inkBounds(lines: [CTLine], origins: [CGPoint]) -> CGRect {
        var out = CGRect.null
        for (line, origin) in zip(lines, origins) {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let bounds = CTRunGetImageBounds(run, nil, CFRange(location: 0, length: 0))
                if !bounds.isEmpty {
                    out = out.union(CGRect(x: origin.x + bounds.minX, y: origin.y - bounds.maxY, width: bounds.width, height: bounds.height))
                }
            }
        }
        return out
    }

    package var singleInk: LoomCGColor?? {
        if inkResolved { return resolvedSingleInk }
        inkResolved = true
        resolvedSingleInk = singleInk(lines)
        return resolvedSingleInk
    }

    private func singleInk(_ lines: [CTLine]) -> LoomCGColor?? {
        let fontKey = kCTFontAttributeName as NSString
        var first: LoomCGColor?
        var seen = false
        for line in lines {
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                let color = runInk(attributes)
                if let color, color.alpha == 0 { continue }
                if let font = attributes[fontKey], CFGetTypeID(font as CFTypeRef) == CTFontGetTypeID(), CTFontGetSymbolicTraits(font as! CTFont).contains(.traitColorGlyphs) { return .none }
                if !seen {
                    first = color
                    seen = true
                } else if first != color {
                    return .none
                }
            }
        }
        return .some(first)
    }

    package func draw(in ctx: LoomCGContext, color: LoomCGColor, backingScale: CGFloat = 1, selection: (range: NSRange, color: LoomCGColor)? = nil, spoiler: SpoilerMode = .hidden) {
        if key.host != nil {
            drawHost(in: ctx, color: color, backingScale: backingScale, selection: selection, spoiler: spoiler)
            return
        }
        drawSelection(selection, in: ctx)
        if !quotes.isEmpty { drawQuotes(in: ctx) }
        if !backgrounds.isEmpty { drawBackgrounds(in: ctx) }
        ctx.saveGState()
        if !spoilers.isEmpty, spoiler != .shown {
            let rects = spoilerRects()
            if spoiler == .only {
                ctx.clip(to: rects)
            } else {
                ctx.addRects(rects)
                ctx.addRect(ctx.boundingBoxOfClipPath)
                ctx.clip(using: .evenOdd)
            }
        }
        configureGlyphDrawing(in: ctx, smooth: smoothFonts(at: backingScale))
        ctx.setFillColor(color)
        ctx.setStrokeColor(color)
        let recolored = inkColors != nil
        for (line, o) in zip(lines, origins) {
            ctx.textPosition = o
            if recolored {
                drawRuns(line, at: o, color: color, in: ctx)
            } else if usesNativeFont, !inks.isEmpty {
                for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                    ctx.textPosition = o
                    CTRunDraw(run, ctx, CFRange(location: 0, length: 0))
                }
            } else {
                CTLineDraw(line, ctx)
            }
        }
        if !legacyStrikes.isEmpty { drawLegacyStrikes(color: color, in: ctx) }
        if underlined {
            for (line, o) in zip(lines, origins) { drawUnderlines(line, at: o, color: color, in: ctx) }
        }
        ctx.restoreGState()
        if !images.isEmpty { drawImages(in: ctx) }
    }

    private func drawHost(in ctx: LoomCGContext, color: LoomCGColor, backingScale: CGFloat, selection: (range: NSRange, color: LoomCGColor)?, spoiler: SpoilerMode) {
        ctx.saveGState()
        configureGlyphDrawing(in: ctx, smooth: smoothFonts(at: backingScale))
        drawSelection(selection, in: ctx)
        if let decoration = hostDecoration {
            decoration.draw(ctx, spoiler == .only ? .glyphsOnly : .full) {
                if decoration.clipsGlyphsToSelection {
                    guard let selection else { return }
                    let clip = self.selectionRects(selection.range)
                    guard !clip.isEmpty else { return }
                    ctx.saveGState()
                    ctx.clip(to: clip)
                }
                self.drawHostGlyphs(in: ctx, color: color, spoiler: spoiler)
                if decoration.clipsGlyphsToSelection { ctx.restoreGState() }
            }
        } else {
            drawHostGlyphs(in: ctx, color: color, spoiler: spoiler)
        }
        ctx.restoreGState()
    }

    private func drawHostGlyphs(in ctx: LoomCGContext, color: LoomCGColor, spoiler: SpoilerMode) {
        ctx.saveGState()
        if !spoilers.isEmpty, spoiler != .shown {
            let rects = spoilerRects()
            if spoiler == .only {
                ctx.clip(to: rects)
            } else {
                ctx.addRects(rects)
                ctx.addRect(hostSpoilerMaskBounds ?? ctx.boundingBoxOfClipPath)
                ctx.clip(using: .evenOdd)
            }
        }
        drawFills(backgroundFills, in: ctx)
        ctx.setFillColor(color)
        ctx.setStrokeColor(color)
        for (index, (line, origin)) in zip(lines, origins).enumerated() {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                drawHostRun(run, at: origin, range: CFRange(location: 0, length: CTRunGetGlyphCount(run)), in: ctx)
            }
            if hostLineFills.indices.contains(index), !hostLineFills[index].isEmpty {
                drawFills(hostLineFills[index], in: ctx)
                ctx.setFillColor(color)
            }
        }
        drawFills(fills, in: ctx)
        ctx.restoreGState()
    }

    private func configureGlyphDrawing(in ctx: LoomCGContext, smooth: Bool) {
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsFontSmoothing(smooth)
        ctx.setShouldSmoothFonts(smooth)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    }

    package func drawHostRun(_ run: CTRun, at origin: CGPoint, range: CFRange, in ctx: LoomCGContext) {
        ctx.textPosition = origin
        if let filter = hostContentFilter {
            filter.draw(run, in: ctx, range: range)
        } else {
            CTRunDraw(run, ctx, range)
        }
    }

    private func drawFills(_ fills: [(rect: CGRect, color: LoomCGColor)], in ctx: LoomCGContext) {
        for fill in fills {
            ctx.setFillColor(fill.color)
            ctx.fill(fill.rect)
        }
    }

    package static let inkKey = LoomTextKeys.ink
    package static let underlineKey = LoomTextKeys.underline

    package func attributed(_ range: NSRange) -> NSAttributedString? {
        guard range.location != NSNotFound, range.length > 0, NSMaxRange(range) <= string.length else { return nil }
        let out = NSMutableAttributedString(string: string.substring(with: range))
        let fontKey = kCTFontAttributeName as NSString
        let strikeKey = NSAttributedString.Key.strikethroughStyle.rawValue as NSString
        for line in lines {
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let r = CTRunGetStringRange(run)
                let lo = max(r.location, range.location), hi = min(r.location + r.length, NSMaxRange(range))
                guard lo < hi else { continue }
                let target = NSRange(location: lo - range.location, length: hi - lo)
                let attributes = CTRunGetAttributes(run) as NSDictionary
                if let font = attributes[fontKey], CFGetTypeID(font as CFTypeRef) == CTFontGetTypeID() {
                    out.addAttribute(.font, value: font as! LoomFont, range: target)
                }
                if let strike = attributes[strikeKey] { out.addAttribute(.strikethroughStyle, value: strike, range: target) }
                if attributes[LoomLegacyStrike.key.rawValue as NSString] != nil { out.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: target) }
                if attributes[TextBox.underlineKey.rawValue as NSString] != nil { out.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: target) }
            }
        }
        for link in links {
            let lo = max(link.range.location, range.location), hi = min(NSMaxRange(link.range), NSMaxRange(range))
            guard lo < hi else { continue }
            out.addAttribute(.link, value: link.target, range: NSRange(location: lo - range.location, length: hi - lo))
        }
        return out
    }

    private func drawRuns(_ line: CTLine, at origin: CGPoint, color: LoomCGColor, in ctx: LoomCGContext) {
        let fontKey = kCTFontAttributeName as NSString
        var glyphs: [LoomCGGlyph] = []
        var positions: [CGPoint] = []
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let font = attributes[fontKey], CFGetTypeID(font as CFTypeRef) == CTFontGetTypeID() else {
                CTRunDraw(run, ctx, CFRange(location: 0, length: 0))
                continue
            }
            let fill = runInk(attributes) ?? color
            if fill.alpha == 0 { continue }
            if glyphs.count < count {
                glyphs = [LoomCGGlyph](repeating: 0, count: count)
                positions = [CGPoint](repeating: .zero, count: count)
            }
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            ctx.textPosition = origin
            ctx.setFillColor(fill)
            CTFontDrawGlyphs(font as! CTFont, glyphs, positions, count, ctx)
        }
        ctx.setFillColor(color)
    }

    private func drawUnderlines(_ line: CTLine, at o: CGPoint, color: LoomCGColor, in ctx: LoomCGContext) {
        let runs = CTLineGetGlyphRuns(line) as! [CTRun]
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard attributes[TextBox.underlineKey.rawValue as NSString] != nil else { continue }
            let range = CTRunGetStringRange(run)
            let lower = floor(CTLineGetOffsetForStringIndex(line, range.location, nil))
            let upper = ceil(CTLineGetOffsetForStringIndex(line, range.location + range.length, nil))
            let fill = runInk(attributes) ?? color
            ctx.setFillColor(fill)
            ctx.fill(CGRect(x: o.x + min(lower, upper), y: o.y + 1, width: abs(upper - lower), height: 1))
        }
        ctx.setFillColor(color)
    }

    package func drawImages(in ctx: LoomCGContext) {
        let scale = max(1, abs(ctx.ctm.a))
        let rects = embeddedRects(images.map { $0.range })
        for (image, rect) in zip(images.map { $0.image }, rects) {
            guard let rect = rect else { continue }
            let w = CGFloat(image.width) / imageScale, h = CGFloat(image.height) / imageScale
            let x = floor((rect.midX - w / 2) * scale) / scale
            let y = floor((rect.midY - h / 2 + 1) * scale) / scale
            ctx.saveGState()
            ctx.translateBy(x: x, y: y + h)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.restoreGState()
        }
    }
}
#endif
