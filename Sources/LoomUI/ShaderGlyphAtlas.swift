import Foundation
import LoomGeometry
import CoreText
import LoomCore

struct LoomGlyphAtlasSpec: Equatable {
    static let maxGlyphs = 256
    static let fields: Set<String> = ["glyphs", "size", "weight", "design", "features", "font", "digits", "outline", "wrap", "filter"]

    let glyphs: [String]
    let font: FontSpec
    let outline: Bool

    init?(_ fields: LoomRecord) {
        guard case let .string(text)? = fields["glyphs"], !text.isEmpty, text.utf8.count <= 4096 else { return nil }
        for key in fields.keys where !LoomGlyphAtlasSpec.fields.contains(key) { return nil }
        var seen = Set<String>()
        var list: [String] = []
        for character in text {
            let glyph = String(character)
            if seen.insert(glyph).inserted { list.append(glyph) }
        }
        guard list.count <= LoomGlyphAtlasSpec.maxGlyphs else { return nil }
        glyphs = list
        var spec = FontSpec()
        if let size = fields["size"] {
            guard let d = size.asDouble, d.isFinite, d >= 1, d <= 200 else { return nil }
            spec.size = CGFloat(d)
        }
        if let weight = fields["weight"] {
            guard case let .string(w) = weight else { return nil }
            spec.weight = w
        }
        if let style = fields["font"] {
            guard case let .string(s) = style else { return nil }
            spec.style = s
        }
        if let design = fields["design"] { spec.design = FontSpec.designCode(design) }
        if let features = fields["features"] { spec.featureSet = LoomFontFeatures.set(of: features) }
        if let digits = fields["digits"] { spec.digits = digits.isTruthy }
        font = spec
        outline = fields["outline"]?.isTruthy ?? false
    }
}

struct LoomGlyphOutlineCell {
    let glyph: String
    let path: CGPath
    let rect: CGRect
    let width: Int
    let height: Int

    init?(glyph: String, font: LoomFont, scale: CGFloat) {
        let label = LoomCoreTextBackend.Label(glyph, font: font)
        let advance = label.size.width
        let line = label.line
        let path = CGMutablePath()
        for case let run as CTRun in CTLineGetGlyphRuns(line) as NSArray {
            let count = CTRunGetGlyphCount(run)
            guard count > 0, let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { continue }
            let ctFont = runFont as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            for i in 0..<count {
                if let outline = CTFontCreatePathForGlyph(ctFont, glyphs[i], nil) {
                    path.addPath(outline, transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: positions[i].x - advance / 2, ty: -positions[i].y))
                }
            }
        }
        guard !path.isEmpty else { return nil }
        let ink = path.boundingBoxOfPath.insetBy(dx: -2 / scale, dy: -2 / scale)
        rect = CGRect(x: floor(ink.minX * scale) / scale, y: floor(ink.minY * scale) / scale,
                      width: ceil(ink.width * scale + 1) / scale, height: ceil(ink.height * scale + 1) / scale)
        width = max(1, Int((rect.width * scale).rounded()))
        height = max(1, Int((rect.height * scale).rounded()))
        self.glyph = glyph
        self.path = path
    }
}

struct LoomGlyphAtlasLayout {
    let glyphs: [String]
    let lines: [CTLine]
    let outlines: [LoomGlyphOutlineCell]
    let columns: Int
    let rows: Int
    let cellPixels: (width: Int, height: Int)
    let originPixels: (x: Int, y: Int)
    let scale: CGFloat

    var pixelWidth: Int { columns * cellPixels.width }
    var pixelHeight: Int { rows * cellPixels.height }

    init?(outlines glyphs: [String], font: LoomFont, scale rawScale: CGFloat) {
        guard !glyphs.isEmpty, rawScale.isFinite else { return nil }
        let scale = max(1, min(4, rawScale))
        let cells = glyphs.compactMap { LoomGlyphOutlineCell(glyph: $0, font: font, scale: scale) }
        guard !cells.isEmpty else { return nil }
        let cellWidth = (cells.map(\.width).max() ?? 1) + 2
        let cellHeight = (cells.map(\.height).max() ?? 1) + 2
        let columns = max(1, min(cells.count, max(1, 2048 / cellWidth), 16))
        let rows = (cells.count + columns - 1) / columns
        guard LoomShaderTextureSpec.valid(columns * cellWidth, rows * cellHeight) else { return nil }
        self.glyphs = cells.map(\.glyph)
        lines = []
        outlines = cells
        self.columns = columns
        self.rows = rows
        cellPixels = (cellWidth, cellHeight)
        originPixels = (1, 1)
        self.scale = scale
    }

    init?(glyphs: [String], font: LoomFont, scale rawScale: CGFloat) {
        guard !glyphs.isEmpty, rawScale.isFinite else { return nil }
        let scale = max(1, min(4, rawScale))
        var minX: CGFloat = 0, maxX: CGFloat = 0, minY: CGFloat = 0, maxY: CGFloat = 0
        var lines: [CTLine] = []
        lines.reserveCapacity(glyphs.count)
        for glyph in glyphs {
            let line = LoomCoreTextBackend.line(glyph, font: font, ink: .white)
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let advance = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
            let ink = CTLineGetImageBounds(line, nil)
            minX = min(minX, ink.isNull ? 0 : ink.minX)
            maxX = max(maxX, advance, ink.isNull ? 0 : ink.maxX)
            minY = min(minY, -descent, ink.isNull ? 0 : ink.minY)
            maxY = max(maxY, ascent, ink.isNull ? 0 : ink.maxY)
            lines.append(line)
        }
        let pad: CGFloat = 1
        let left = Int(((-minX + pad) * scale).rounded(.up))
        let top = Int(((maxY + pad) * scale).rounded(.up))
        let right = Int(((maxX + pad) * scale).rounded(.up))
        let bottom = Int(((-minY + pad) * scale).rounded(.up))
        let cellWidth = left + right, cellHeight = top + bottom
        guard cellWidth > 0, cellHeight > 0 else { return nil }
        let columns = max(1, min(glyphs.count, max(1, 2048 / cellWidth), 16))
        let rows = (glyphs.count + columns - 1) / columns
        guard LoomShaderTextureSpec.valid(columns * cellWidth, rows * cellHeight) else { return nil }
        self.glyphs = glyphs
        self.lines = lines
        outlines = []
        self.columns = columns
        self.rows = rows
        cellPixels = (cellWidth, cellHeight)
        originPixels = (left, top)
        self.scale = scale
    }

    func cells() -> (byGlyph: [String: LoomAtlasCell], ordered: [LoomAtlasCell]) {
        let w = Float(pixelWidth), h = Float(pixelHeight)
        if !outlines.isEmpty {
            var byGlyph: [String: LoomAtlasCell] = [:]
            var ordered: [LoomAtlasCell] = []
            for (i, outline) in outlines.enumerated() {
                let x = (i % columns) * cellPixels.width + originPixels.x, y = (i / columns) * cellPixels.height + originPixels.y
                let cell = LoomAtlasCell(uv: [Float(x) / w, Float(y) / h, Float(outline.width) / w, Float(outline.height) / h],
                                         size: (Float(outline.rect.width), Float(outline.rect.height)),
                                         offset: (Float(outline.rect.midX), Float(outline.rect.midY)))
                byGlyph[outline.glyph] = cell
                ordered.append(cell)
            }
            return (byGlyph, ordered)
        }
        let size = (Float(cellPixels.width) / Float(scale), Float(cellPixels.height) / Float(scale))
        let offset = (size.0 / 2 - Float(originPixels.x) / Float(scale), size.1 / 2 - Float(originPixels.y) / Float(scale))
        var byGlyph: [String: LoomAtlasCell] = [:]
        var ordered: [LoomAtlasCell] = []
        for (i, glyph) in glyphs.enumerated() {
            let c = i % columns, r = i / columns
            let cell = LoomAtlasCell(uv: [Float(c * cellPixels.width) / w, Float(r * cellPixels.height) / h, Float(cellPixels.width) / w, Float(cellPixels.height) / h], size: size, offset: offset)
            byGlyph[glyph] = cell
            ordered.append(cell)
        }
        return (byGlyph, ordered)
    }

    func render() -> CGImage? {
        guard let ctx = LoomRasterSpace.context(width: pixelWidth, height: pixelHeight) else { return nil }
        if !outlines.isEmpty {
            ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
            ctx.scaleBy(x: 1, y: -1)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            for (i, outline) in outlines.enumerated() {
                let x = (i % columns) * cellPixels.width + originPixels.x, y = (i / columns) * cellPixels.height + originPixels.y
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(x), y: CGFloat(y))
                ctx.scaleBy(x: scale, y: scale)
                ctx.translateBy(x: -outline.rect.minX, y: -outline.rect.minY)
                ctx.addPath(outline.path)
                ctx.fillPath()
                ctx.restoreGState()
            }
            return ctx.makeImage()
        }
        ctx.setShouldSmoothFonts(false)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.textMatrix = .identity
        ctx.scaleBy(x: scale, y: scale)
        for (i, line) in lines.enumerated() {
            let c = i % columns, r = i / columns
            let x = CGFloat(c * cellPixels.width + originPixels.x) / scale
            let y = CGFloat(pixelHeight - r * cellPixels.height - originPixels.y) / scale
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, ctx)
        }
        return ctx.makeImage()
    }
}
