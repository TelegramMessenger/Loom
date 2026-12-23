import CoreText
import Foundation
import LoomCore

extension TextBox {
    static let pieceRange = 1 << 20

    static func pieceRange(_ value: Value) -> (from: Int, to: Int)? {
        guard case let .list(bounds) = value, bounds.count == 2, let from = bounds[0].asInt, let to = bounds[1].asInt,
              abs(from) <= pieceRange, abs(to) <= pieceRange else { return nil }
        return (from, to)
    }

    var supportsPieces: Bool { key.host == nil && spoilers.isEmpty && emojis.isEmpty && images.isEmpty && backgrounds.isEmpty && quotes.isEmpty }

    func piece(_ range: (from: Int, to: Int)) -> TextBox {
        let copy = TextBox(key: key, width: width, lines: lines, origins: origins, size: size, usesNativeFont: usesNativeFont)
        copy.piece = range
        copy.pieceSource = serial
        copy.links = links
        copy.string = string
        copy.lineHeight = lineHeight
        copy.imageScale = imageScale
        copy.inks = inks
        copy.inkColors = inkColors
        copy.inkVersion = inkVersion
        copy.usedInks = usedInks
        copy.drawnColors = drawnColors
        copy.truncationInk = truncationInk
        copy.paletteIdentity = paletteIdentity
        copy.hasStrike = hasStrike
        copy.wrapped = wrapped
        copy.truncated = truncated
        copy.truncationSource = truncationSource
        return copy
    }

    func isPiece(of source: TextBox, _ range: (from: Int, to: Int)) -> Bool {
        pieceSource == source.serial && piece.map { $0.from == range.from && $0.to == range.to } == true && inkVersion == source.inkVersion
    }

    func pieceGlyphs(_ run: CTRun, _ range: (from: Int, to: Int)) -> [CFRange] {
        let n = CTRunGetGlyphCount(run)
        guard n > 0 else { return [] }
        let token = (CTRunGetAttributes(run) as NSDictionary)[LoomCoreTextBackend.truncationTokenKey.rawValue as NSString] != nil
        if token { return range.from <= -1 && -1 < range.to ? [CFRange(location: 0, length: n)] : [] }
        var indices = [CFIndex](repeating: 0, count: n)
        CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
        var out: [CFRange] = []
        var start = -1
        for g in 0 ... n {
            let inside = g < n && indices[g] >= range.from && indices[g] < range.to
            if inside, start < 0 { start = g }
            if !inside, start >= 0 {
                out.append(CFRange(location: start, length: g - start))
                start = -1
            }
        }
        return out
    }

    static let pieceEdge: CGFloat = 100_000

    func pieceDevice(_ position: CGFloat, x: CGFloat, in ctx: CGContext) -> CGFloat {
        guard abs(x) < TextBox.pieceEdge else { return position }
        let d = ctx.convertToDeviceSpace(CGPoint(x: position, y: 0))
        return ctx.convertToUserSpace(CGPoint(x: d.x.rounded(), y: d.y)).x
    }

    func pieceSlabs(_ run: CTRun, _ range: (from: Int, to: Int), anyDirection: Bool = false) -> [(minX: CGFloat, maxX: CGFloat)]? {
        guard anyDirection || CTRunGetStatus(run).contains(.rightToLeft) else { return nil }
        let n = CTRunGetGlyphCount(run)
        guard n > 0 else { return [] }
        var indices = [CFIndex](repeating: 0, count: n)
        var positions = [CGPoint](repeating: .zero, count: n)
        var advances = [CGSize](repeating: .zero, count: n)
        CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
        CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
        CTRunGetAdvances(run, CFRange(location: 0, length: 0), &advances)
        let owners = (0 ..< n).filter { advances[$0].width > 0 }.sorted { positions[$0].x < positions[$1].x }
        var slabs: [(minX: CGFloat, maxX: CGFloat)] = []
        for (k, g) in owners.enumerated() where indices[g] >= range.from && indices[g] < range.to {
            let minX = k == 0 ? -TextBox.pieceEdge : positions[g].x
            let maxX = k + 1 == owners.count ? TextBox.pieceEdge : positions[owners[k + 1]].x
            if let last = slabs.last, last.maxX == minX {
                slabs[slabs.count - 1].maxX = maxX
            } else {
                slabs.append((minX, maxX))
            }
        }
        return slabs
    }

    func drawPiece(_ range: (from: Int, to: Int), recolored: Bool, color: CGColor, in ctx: CGContext) {
        func device(_ x: CGFloat) -> CGFloat {
            guard abs(x) < TextBox.pieceEdge else { return x }
            let d = ctx.convertToDeviceSpace(CGPoint(x: x, y: 0))
            return ctx.convertToUserSpace(CGPoint(x: d.x.rounded(), y: d.y)).x
        }
        for (line, o) in zip(lines, origins) {
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let slabs = pieceSlabs(run, range)
                let parts = slabs == nil ? pieceGlyphs(run, range) : []
                guard !(slabs?.isEmpty ?? parts.isEmpty) else { continue }
                if recolored {
                    let fill = runInk(CTRunGetAttributes(run) as NSDictionary) ?? color
                    if fill.alpha == 0 { continue }
                    ctx.setFillColor(fill)
                }
                if let slabs {
                    for slab in slabs {
                        let minX = device(o.x + slab.minX), maxX = device(o.x + slab.maxX)
                        guard maxX > minX else { continue }
                        ctx.saveGState()
                        ctx.clip(to: CGRect(x: minX, y: -TextBox.pieceEdge, width: maxX - minX, height: 2 * TextBox.pieceEdge))
                        ctx.textPosition = o
                        CTRunDraw(run, ctx, CFRange(location: 0, length: 0))
                        ctx.restoreGState()
                    }
                    continue
                }
                for part in parts {
                    ctx.textPosition = o
                    CTRunDraw(run, ctx, part)
                }
            }
        }
        if recolored { ctx.setFillColor(color) }
    }

    func pieceInk(_ range: (from: Int, to: Int)) -> CGRect {
        var out = CGRect.null
        for (line, o) in zip(lines, origins) {
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let slabs = pieceSlabs(run, range)
                let parts = slabs == nil ? pieceGlyphs(run, range) : [CFRange(location: 0, length: CTRunGetGlyphCount(run))]
                guard !(slabs?.isEmpty ?? parts.isEmpty) else { continue }
                let n = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: n)
                var positions = [CGPoint](repeating: .zero, count: n)
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
                let font = loomRunFont(run)
                var ink = CGRect.null
                for part in parts {
                    for g in part.location ..< part.location + part.length {
                        var bounds = CGRect.zero
                        if let font {
                            var glyph = glyphs[g]
                            CTFontGetBoundingRectsForGlyphs(font, .default, &glyph, &bounds, 1)
                            bounds = bounds.offsetBy(dx: positions[g].x, dy: positions[g].y)
                        } else {
                            bounds = CTRunGetImageBounds(run, nil, CFRange(location: g, length: 1))
                        }
                        guard !bounds.isEmpty, !bounds.isNull else { continue }
                        ink = ink.union(bounds)
                    }
                }
                guard !ink.isNull else { continue }
                if let slabs {
                    for slab in slabs {
                        let minX = max(ink.minX, slab.minX) - 1, maxX = min(ink.maxX, slab.maxX) + 1
                        guard maxX > minX else { continue }
                        out = out.union(CGRect(x: o.x + minX, y: o.y - ink.maxY, width: maxX - minX, height: ink.height))
                    }
                } else {
                    out = out.union(CGRect(x: o.x + ink.minX, y: o.y - ink.maxY, width: ink.width, height: ink.height))
                }
            }
        }
        if underlined {
            for (line, o) in zip(lines, origins) {
                for underline in underlines(line) {
                    for slab in underline.slabs ?? [] {
                        let minX = max(underline.minX, slab.minX), maxX = min(underline.maxX, slab.maxX)
                        guard maxX > minX else { continue }
                        out = out.union(CGRect(x: o.x + minX, y: o.y + 1, width: maxX - minX, height: 1))
                    }
                }
            }
        }
        return out.isNull ? .zero : out
    }
}
