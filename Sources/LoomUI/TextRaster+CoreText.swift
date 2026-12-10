#if canImport(CoreText)
#if canImport(AppKit)
import AppKit
#endif
#if canImport(CoreText)
import CoreText
#endif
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
}
#endif
