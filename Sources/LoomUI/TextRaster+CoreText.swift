import AppKit
import CoreText
import LoomCore
import LoomGeometry

final class LoomGlyphInk {
    private struct Slot {
        var glyph: UInt32 = .max
        var minX: Float = 0
        var minY: Float = 0
        var maxX: Float = 0
        var maxY: Float = 0
    }

    static let shared = LoomGlyphInk()
    private static let slots = 256
    private static let fontLimit = 64
    private let lock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()
    private var tables: [ObjectIdentifier: (font: CTFont, slots: UnsafeMutablePointer<Slot>)] = [:]

    func purge() {
        os_unfair_lock_lock(lock)
        for t in tables.values { t.slots.deallocate() }
        tables.removeAll()
        os_unfair_lock_unlock(lock)
    }

    private func table(_ font: CTFont) -> UnsafeMutablePointer<Slot> {
        let id = ObjectIdentifier(font)
        if let t = tables[id] { return t.slots }
        if tables.count >= LoomGlyphInk.fontLimit {
            for t in tables.values { t.slots.deallocate() }
            tables.removeAll()
        }
        let p = UnsafeMutablePointer<Slot>.allocate(capacity: LoomGlyphInk.slots)
        p.initialize(repeating: Slot(), count: LoomGlyphInk.slots)
        tables[id] = (font, p)
        return p
    }

    func bounds(_ line: CTLine, into b: inout (minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat)) -> Bool {
        let runs = CTLineGetGlyphRuns(line)
        let fontKey = Unmanaged.passUnretained(kCTFontAttributeName).toOpaque()
        for r in 0..<CFArrayGetCount(runs) {
            let run = unsafeBitCast(CFArrayGetValueAtIndex(runs, r), to: CTRun.self)
            let n = CTRunGetGlyphCount(run)
            guard n > 0 else { continue }
            guard let value = CFDictionaryGetValue(CTRunGetAttributes(run), fontKey) else { return false }
            let font = unsafeBitCast(value, to: CTFont.self)
            if CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) { return false }
            withUnsafeTemporaryAllocation(of: LoomCGGlyph.self, capacity: n) { gbuf in
                withUnsafeTemporaryAllocation(of: CGPoint.self, capacity: n) { pbuf in
                    let glyphs: UnsafePointer<LoomCGGlyph>
                    if let p = CTRunGetGlyphsPtr(run) { glyphs = p } else {
                        CTRunGetGlyphs(run, CFRange(location: 0, length: n), gbuf.baseAddress!)
                        glyphs = UnsafePointer(gbuf.baseAddress!)
                    }
                    let positions: UnsafePointer<CGPoint>
                    if let p = CTRunGetPositionsPtr(run) { positions = p } else {
                        CTRunGetPositions(run, CFRange(location: 0, length: n), pbuf.baseAddress!)
                        positions = UnsafePointer(pbuf.baseAddress!)
                    }
                    os_unfair_lock_lock(lock)
                    let t = table(font)
                    for k in 0..<n {
                        var g = glyphs[k]
                        let i = Int(g) & (LoomGlyphInk.slots - 1)
                        if t[i].glyph != UInt32(g) {
                            var rect = CGRect.zero
                            CTFontGetBoundingRectsForGlyphs(font, .default, &g, &rect, 1)
                            t[i] = rect.isEmpty ? Slot(glyph: UInt32(g), minX: 1, minY: 1, maxX: 0, maxY: 0) : Slot(glyph: UInt32(g), minX: Float(rect.minX), minY: Float(rect.minY), maxX: Float(rect.maxX), maxY: Float(rect.maxY))
                        }
                        let s = t[i]
                        guard s.maxX >= s.minX else { continue }
                        let x = positions[k].x, y = positions[k].y
                        b.minX = min(b.minX, x + CGFloat(s.minX))
                        b.maxX = max(b.maxX, x + CGFloat(s.maxX))
                        b.minY = min(b.minY, y + CGFloat(s.minY))
                        b.maxY = max(b.maxY, y + CGFloat(s.maxY))
                    }
                    os_unfair_lock_unlock(lock)
                }
            }
        }
        return true
    }
}

extension TextBox {
    func glyphInk(decorated: Bool) -> CGRect? {
        var out = CGRect.null
        for (line, o) in zip(lines, origins) {
            var b = (minX: CGFloat.infinity, minY: CGFloat.infinity, maxX: -CGFloat.infinity, maxY: -CGFloat.infinity)
            guard LoomGlyphInk.shared.bounds(line, into: &b) else { return nil }
            if decorated {
                let t = CTLineGetBoundsWithOptions(line, [])
                b = (min(b.minX, t.minX), min(b.minY, t.minY), max(b.maxX, t.maxX), max(b.maxY, t.maxY))
            }
            guard b.maxX > b.minX, b.maxY > b.minY else { continue }
            out = out.union(CGRect(x: o.x + b.minX, y: o.y - b.maxY, width: b.maxX - b.minX, height: b.maxY - b.minY))
        }
        return out.isNull ? .zero : out
    }

    func runInk(_ attributes: NSDictionary) -> LoomCGColor? {
        if let colors = inkColors, let i = attributes[TextBox.inkKey.rawValue as NSString] as? Int, i < colors.count { return colors[i] }
        guard let value = attributes[NSAttributedString.Key.foregroundColor.rawValue as NSString] ?? attributes[kCTForegroundColorAttributeName as NSString] else { return nil }
        if let value = value as? NSColor { return value.cgColor }
        if CFGetTypeID(value as CFTypeRef) == LoomCGColor.typeID { return (value as! LoomCGColor) }
        return nil
    }

    static func inkBounds(lines: [CTLine], origins: [CGPoint]) -> CGRect {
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

    var singleInk: LoomCGColor?? {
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

    func draw(in ctx: LoomCGContext, color: LoomCGColor, height: CGFloat, backingScale: CGFloat = 1, selection: (range: NSRange, color: LoomCGColor)? = nil, spoiler: SpoilerMode = .hidden) {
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
            ctx.translateBy(x: 0, y: height)
            ctx.scaleBy(x: 1, y: -1)
            for (line, o) in zip(lines, origins) { drawUnderlines(line, at: o, height: height, color: color, in: ctx) }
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

    private func drawSelection(_ selection: (range: NSRange, color: LoomCGColor)?, in ctx: LoomCGContext) {
        guard let selection else { return }
        let rects = selectionRects(selection.range)
        guard let height = rects.map(\.height).min() else { return }
        ctx.setFillColor(selection.color)
        ctx.addPath(LoomSelectionShape.path(rects, radius: LoomSelectionShape.radius(lineHeight: height)))
        ctx.fillPath()
    }

    func drawHostRun(_ run: CTRun, at origin: CGPoint, range: CFRange, in ctx: LoomCGContext) {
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

    static let underlineKey = LoomTextKeys.underline

    func attributed(_ range: NSRange) -> NSAttributedString? {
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
                    out.addAttribute(.font, value: font as! NSFont, range: target)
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

    private func drawUnderlines(_ line: CTLine, at o: CGPoint, height: CGFloat, color: LoomCGColor, in ctx: LoomCGContext) {
        let runs = CTLineGetGlyphRuns(line) as! [CTRun]
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard attributes[TextBox.underlineKey.rawValue as NSString] != nil else { continue }
            let range = CTRunGetStringRange(run)
            let lower = floor(CTLineGetOffsetForStringIndex(line, range.location, nil))
            let upper = ceil(CTLineGetOffsetForStringIndex(line, range.location + range.length, nil))
            let fill = runInk(attributes) ?? color
            ctx.setFillColor(fill)
            ctx.fill(CGRect(x: o.x + min(lower, upper), y: height - o.y - 2, width: abs(upper - lower), height: 1))
        }
        ctx.setFillColor(color)
    }

    func drawImages(in ctx: LoomCGContext) {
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

    func drawBackgrounds(in ctx: LoomCGContext) {
        var blocks: [(range: NSRange, color: LoomCGColor, ascent: CGFloat, descent: CGFloat)] = []
        for bg in backgrounds {
            if bg.block {
                if let i = blocks.firstIndex(where: { $0.color == bg.color && NSMaxRange($0.range) == bg.range.location }) {
                    blocks[i].range.length += bg.range.length
                    blocks[i].ascent = max(blocks[i].ascent, bg.ascent)
                    blocks[i].descent = max(blocks[i].descent, bg.descent)
                } else {
                    blocks.append((bg.range, bg.color, bg.ascent, bg.descent))
                }
                continue
            }
            ctx.setFillColor(bg.color)
            for (i, line) in textLines.enumerated() {
                let r = line.range
                let lo = max(bg.range.location, r.location), hi = min(bg.range.location + bg.range.length, r.location + r.length)
                guard lo < hi else { continue }
                let o = origins[i]
                if bg.badge {
                    let m = line.metrics
                    let x0 = o.x + line.offset(at: lo)
                    let x1 = o.x + line.offset(at: hi) + (hi == NSMaxRange(bg.range) ? TextBox.badgeTrail : 0)
                    let lineHeight = m.ascent + m.descent + m.leading + TextBox.badgeGrow
                    let glyphCenter = o.y - (bg.ascent - bg.descent) / 2
                    let rect = CGRect(x: x0, y: glyphCenter - lineHeight / 2, width: x1 - x0, height: lineHeight)
                    ctx.addPath(LoomCGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil))
                    ctx.fillPath()
                    continue
                }
                let x0 = o.x + line.offset(at: lo) - (lo == bg.range.location ? bg.pad : 0)
                let x1 = o.x + line.offset(at: hi)
                let rect = CGRect(x: max(0, x0), y: o.y - bg.ascent - 1, width: x1 - max(0, x0), height: bg.ascent + bg.descent + 2)
                ctx.addPath(LoomCGPath(roundedRect: rect, cornerWidth: min(4, rect.height / 2), cornerHeight: min(4, rect.height / 2), transform: nil))
                ctx.fillPath()
            }
        }
        for block in blocks {
            let rects = blockRects(block.range, ascent: block.ascent, descent: block.descent)
            TextBox.fillBlock(rects, color: block.color, in: ctx)
        }
    }

    static func fillBlock(_ rects: [CGRect], color: LoomCGColor, in ctx: LoomCGContext) {
        guard !rects.isEmpty else { return }
        let outer = rects.count == 1 ? rects[0].height / 2 : 10
        let clear = LoomCGColor(gray: 0, alpha: 0)
        func full(_ p: CGPoint, _ corner: Int, _ r: CGFloat) {
            let dx: CGFloat = corner % 2 == 0 ? 0 : -r, dy: CGFloat = corner < 2 ? 0 : -r
            ctx.clear(CGRect(x: p.x + dx, y: p.y + dy, width: r, height: r))
            ctx.setFillColor(color)
            ctx.fillEllipse(in: CGRect(x: p.x + dx * 2, y: p.y + dy * 2, width: r * 2, height: r * 2))
        }
        func joint(_ p: CGPoint, _ corner: Int, _ r: CGFloat) {
            let left = corner % 2 == 0, upper = corner < 2
            ctx.setFillColor(color)
            ctx.fill(CGRect(x: left ? p.x - r : p.x, y: upper ? p.y : p.y - r, width: r, height: r))
            ctx.setFillColor(clear)
            ctx.fillEllipse(in: CGRect(x: left ? p.x - r * 2 : p.x, y: upper ? p.y : p.y - r * 2, width: r * 2, height: r * 2))
        }
        ctx.saveGState()
        ctx.clip(to: rects.dropFirst().reduce(rects[0]) { $0.union($1) })
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setBlendMode(.copy)
        ctx.setFillColor(color)
        for rect in rects { ctx.fill(rect) }
        for i in rects.indices {
            let rect = rects[i]
            let previous: CGRect? = i > 0 ? rects[i - 1] : nil
            let next: CGRect? = i + 1 < rects.count ? rects[i + 1] : nil
            func gap(_ a: CGRect?, _ b: CGRect?) -> CGFloat {
                guard let a, let b else { return blockInnerRadius }
                return min(blockInnerRadius, floor((b.minY - a.maxY) / 2))
            }
            if let previous {
                if previous.contains(CGPoint(x: rect.minX, y: rect.minY)) {
                    if abs(rect.minX - previous.minX) >= blockInnerRadius { joint(CGPoint(x: rect.minX, y: previous.maxY), 0, next.map { _ in gap(previous, next) } ?? blockInnerRadius) }
                } else {
                    full(CGPoint(x: rect.minX, y: rect.minY), 0, outer)
                }
                if previous.contains(CGPoint(x: rect.maxX - 1, y: rect.minY)) {
                    if abs(rect.maxX - previous.maxX) >= blockInnerRadius { joint(CGPoint(x: rect.maxX, y: previous.maxY), 1, next.map { _ in gap(previous, next) } ?? blockInnerRadius) }
                } else {
                    full(CGPoint(x: rect.maxX, y: rect.minY), 1, outer)
                }
            } else {
                full(CGPoint(x: rect.minX, y: rect.minY), 0, outer)
                full(CGPoint(x: rect.maxX, y: rect.minY), 1, outer)
            }
            if let next {
                if next.contains(CGPoint(x: rect.minX, y: rect.maxY)) {
                    if abs(rect.maxX - next.maxX) >= blockInnerRadius { joint(CGPoint(x: rect.minX, y: next.minY), 2, previous.map { _ in gap(previous, next) } ?? blockInnerRadius) }
                } else {
                    full(CGPoint(x: rect.minX, y: rect.maxY), 2, outer)
                }
                if next.contains(CGPoint(x: rect.maxX - 1, y: rect.maxY)) {
                    if abs(rect.maxX - next.maxX) >= blockInnerRadius { joint(CGPoint(x: rect.maxX, y: next.minY), 3, previous.map { _ in gap(previous, next) } ?? blockInnerRadius) }
                } else {
                    full(CGPoint(x: rect.maxX, y: rect.maxY), 3, outer)
                }
            } else {
                full(CGPoint(x: rect.minX, y: rect.maxY), 2, outer)
                full(CGPoint(x: rect.maxX, y: rect.maxY), 3, outer)
            }
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
}
