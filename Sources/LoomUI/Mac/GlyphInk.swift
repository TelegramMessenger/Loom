import CoreText
import Foundation
import LoomCore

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
    private final class Table {
        let font: CTFont
        var slots = [Slot](repeating: Slot(), count: LoomGlyphInk.slots)

        init(_ font: CTFont) { self.font = font }
    }

    private let lock = NSLock()
    private var tables: [ObjectIdentifier: Table] = [:]
    private var glyphs: [CGGlyph] = []
    private var positions: [CGPoint] = []

    func purge() {
        lock.lock()
        tables.removeAll()
        glyphs = []
        positions = []
        lock.unlock()
    }

    private func table(_ font: CTFont) -> Table {
        let id = ObjectIdentifier(font)
        if let t = tables[id] { return t }
        if tables.count >= LoomGlyphInk.fontLimit { tables.removeAll() }
        let t = Table(font)
        tables[id] = t
        return t
    }

    func bounds(_ line: CTLine, into b: inout (minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat)) -> Bool {
        let runs = CTLineGetGlyphRuns(line) as NSArray
        for r in 0..<runs.count {
            let run = runs[r] as! CTRun
            let n = CTRunGetGlyphCount(run)
            guard n > 0 else { continue }
            guard let font = loomRunFont(run), !CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) else { return false }
            lock.lock()
            defer { lock.unlock() }
            if n > glyphs.count {
                glyphs = [CGGlyph](repeating: 0, count: n)
                positions = [CGPoint](repeating: .zero, count: n)
            }
            let range = CFRange(location: 0, length: n)
            CTRunGetGlyphs(run, range, &glyphs)
            CTRunGetPositions(run, range, &positions)
            let t = table(font)
            for k in 0..<n {
                var g = glyphs[k]
                let i = Int(g) & (LoomGlyphInk.slots - 1)
                if t.slots[i].glyph != UInt32(g) {
                    var rect = CGRect.zero
                    CTFontGetBoundingRectsForGlyphs(font, .default, &g, &rect, 1)
                    t.slots[i] = rect.isEmpty ? Slot(glyph: UInt32(g), minX: 1, minY: 1, maxX: 0, maxY: 0) : Slot(glyph: UInt32(g), minX: Float(rect.minX), minY: Float(rect.minY), maxX: Float(rect.maxX), maxY: Float(rect.maxY))
                }
                let s = t.slots[i]
                guard s.maxX >= s.minX else { continue }
                let x = positions[k].x, y = positions[k].y
                b.minX = min(b.minX, x + CGFloat(s.minX))
                b.maxX = max(b.maxX, x + CGFloat(s.maxX))
                b.minY = min(b.minY, y + CGFloat(s.minY))
                b.maxY = max(b.maxY, y + CGFloat(s.maxY))
            }
        }
        return true
    }
}

func loomRunFont(_ run: CTRun) -> CTFont? {
    guard let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName],
          CFGetTypeID(font as CFTypeRef) == CTFontGetTypeID() else { return nil }
    return (font as! CTFont)
}

func loomGlyphInk(_ run: CTRun, _ parts: [Range<Int>]) -> CGRect {
    let n = CTRunGetGlyphCount(run)
    var glyphs = [CGGlyph](repeating: 0, count: n)
    var positions = [CGPoint](repeating: .zero, count: n)
    CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
    CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
    let font = loomRunFont(run)
    var ink = CGRect.null
    for g in parts.joined() {
        var bounds = CGRect.zero
        if let font {
            CTFontGetBoundingRectsForGlyphs(font, .default, &glyphs[g], &bounds, 1)
            bounds = bounds.offsetBy(dx: positions[g].x, dy: positions[g].y)
        } else {
            bounds = CTRunGetImageBounds(run, nil, CFRange(location: g, length: 1))
        }
        guard !bounds.isEmpty, !bounds.isNull else { continue }
        ink = ink.union(bounds)
    }
    return ink
}
