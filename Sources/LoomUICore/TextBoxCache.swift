#if canImport(CoreText) || os(Windows)
import Foundation
import LoomCore
import LoomGeometry
#if canImport(CoreText)
import LoomPlatform
#endif

package struct LoomTextBoxCache {
    private struct Entry {
        var key: TextKey?
        var boxes: [TextBox]
        var older: Int32
        var newer: Int32
        var units: Int
    }

    private var index: [TextKey: Int32] = [:]
    private var entries: [Entry] = []
    private var freeSlots: [Int32] = []
    private var oldest: Int32 = -1
    private var newest: Int32 = -1
    package private(set) var count = 0
    package private(set) var evictions = 0
    package private(set) var units = 0
    package var limit: Int
    package var unitLimit: Int

    package init(limit: Int = 4000, unitLimit: Int = 300_000) {
        self.limit = limit
        self.unitLimit = unitLimit
    }

    package static func units(_ key: TextKey) -> Int {
        max(1, key.text.utf16.count + key.markdown.utf16.count)
    }

    package mutating func removeAll() {
        index.removeAll()
        entries.removeAll()
        freeSlots.removeAll()
        oldest = -1
        newest = -1
        count = 0
        units = 0
    }

    package func widths(_ k: TextKey) -> [CGFloat] {
        guard let i = index[k] else { return [] }
        return entries[Int(i)].boxes.map { $0.width }
    }

    package mutating func box(_ k: TextKey, width: CGFloat, adopt: (TextBox) -> Bool) -> TextBox? {
        guard let i = index[k], let j = entries[Int(i)].boxes.firstIndex(where: { $0.serves(width) }) else { return nil }
        let b = entries[Int(i)].boxes[j]
        guard adopt(b) else {
            entries[Int(i)].boxes.remove(at: j)
            count -= 1
            units -= entries[Int(i)].units
            return nil
        }
        touch(i)
        return b
    }

    package mutating func insert(_ b: TextBox, finiteLimit: Int) {
        if let i = index[b.key] {
            if b.width == .greatestFiniteMagnitude {
                if entries[Int(i)].boxes.contains(where: { $0.width == .greatestFiniteMagnitude }) {
                    touch(i)
                    return
                }
            } else {
                var finiteCount = 0
                var oldestFinite = -1
                for (j, existing) in entries[Int(i)].boxes.enumerated() where existing.width < .greatestFiniteMagnitude {
                    if existing.width == b.width {
                        touch(i)
                        return
                    }
                    if oldestFinite < 0 { oldestFinite = j }
                    finiteCount += 1
                }
                while finiteCount >= finiteLimit, oldestFinite >= 0 {
                    entries[Int(i)].boxes.remove(at: oldestFinite)
                    count -= 1
                    units -= entries[Int(i)].units
                    finiteCount -= 1
                    oldestFinite = entries[Int(i)].boxes.firstIndex(where: { $0.width < .greatestFiniteMagnitude }) ?? -1
                }
            }
            entries[Int(i)].boxes.append(b)
            touch(i)
            units += entries[Int(i)].units
        } else {
            let i: Int32
            let entryUnits = Self.units(b.key)
            if let slot = freeSlots.popLast() {
                i = slot
                entries[Int(i)].key = b.key
                entries[Int(i)].boxes = [b]
                entries[Int(i)].units = entryUnits
            } else {
                i = Int32(entries.count)
                entries.append(Entry(key: b.key, boxes: [b], older: -1, newer: -1, units: entryUnits))
            }
            index[b.key] = i
            linkNewest(i)
            units += entryUnits
        }
        count += 1
        while oldest >= 0 && (count > limit || (units > unitLimit && oldest != newest)) {
            let i = oldest
            count -= entries[Int(i)].boxes.count
            units -= entries[Int(i)].boxes.count * entries[Int(i)].units
            free(i)
            evictions += 1
        }
    }

    package mutating func dropSizedBoxes() {
        for i in entries.indices where entries[i].key != nil {
            let boxes = entries[i].boxes
            let kept = boxes.filter { $0.width == .greatestFiniteMagnitude }
            guard kept.count != boxes.count else { continue }
            count -= boxes.count - kept.count
            units -= (boxes.count - kept.count) * entries[i].units
            if kept.isEmpty {
                free(Int32(i))
            } else {
                entries[i].boxes = kept
            }
        }
    }

    private mutating func free(_ i: Int32) {
        unlink(i)
        if let k = entries[Int(i)].key { index[k] = nil }
        entries[Int(i)].key = nil
        entries[Int(i)].boxes = []
        freeSlots.append(i)
    }

    private mutating func unlink(_ i: Int32) {
        let older = entries[Int(i)].older, newer = entries[Int(i)].newer
        if older >= 0 { entries[Int(older)].newer = newer } else { oldest = newer }
        if newer >= 0 { entries[Int(newer)].older = older } else { newest = older }
    }

    private mutating func linkNewest(_ i: Int32) {
        entries[Int(i)].older = newest
        entries[Int(i)].newer = -1
        if newest >= 0 { entries[Int(newest)].newer = i } else { oldest = i }
        newest = i
    }

    private mutating func touch(_ i: Int32) {
        guard i != newest else { return }
        unlink(i)
        linkNewest(i)
    }
}

package final class LoomSharedTextBoxes {
    package struct Key: Hashable {
        package let palette: Int
        package let text: TextKey
        package let width: CGFloat

        package init(palette: Int, text: TextKey, width: CGFloat) {
            self.palette = palette
            self.text = text
            self.width = width
        }
    }

    package static let shared = LoomSharedTextBoxes(limit: 1024)

    private let limit: Int
    private struct WeakBox {
        weak var box: TextBox?
    }
    private var boxes: [Key: WeakBox] = [:]
    private var order: [Key] = []
    private var head = 0
    private let lock = NSLock()

    package init(limit: Int) { self.limit = limit }

    package var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return boxes.count
    }

    package func get(_ key: Key) -> TextBox? {
        lock.lock()
        defer { lock.unlock() }
        return boxes[key]?.box
    }

    package func set(_ key: Key, _ box: TextBox) {
        lock.lock()
        defer { lock.unlock() }
        guard boxes.updateValue(WeakBox(box: box), forKey: key) == nil else { return }
        if order.count < limit {
            order.append(key)
        } else {
            boxes[order[head]] = nil
            order[head] = key
            head = (head + 1) % limit
        }
    }

    package func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        boxes.removeAll()
        order.removeAll()
        head = 0
    }

    private static let paletteLock = NSLock()
    private static var lastPalette: (colors: [String: LoomCGColor], fonts: [String: (CGFloat, String)], nativeFonts: [String: LoomFont], dark: Bool, key: Int)?

    package static func palette(_ theme: LoomTheme) -> Int {
        paletteLock.lock()
        defer { paletteLock.unlock() }
        if let last = lastPalette, last.dark == theme.isDark, last.colors == theme.colors, last.nativeFonts == theme.nativeFonts, last.fonts.count == theme.fontSizes.count,
           last.fonts.allSatisfy({ k, v in theme.fontSizes[k].map { $0.0 == v.0 && $0.1 == v.1 } ?? false }) {
            return last.key
        }
        let key = hash(theme)
        lastPalette = (theme.colors, theme.fontSizes, theme.nativeFonts, theme.isDark, key)
        return key
    }

    private static func hash(_ theme: LoomTheme) -> Int {
        var colorHash = 0
        for (k, c) in theme.colors {
            var h = Hasher()
            h.combine(k)
            if let comps = c.components { for v in comps { h.combine(v) } }
            colorHash = colorHash &+ h.finalize()
        }
        var fontHash = 0
        for (k, f) in theme.fontSizes {
            var h = Hasher()
            h.combine(k)
            h.combine(f.0)
            h.combine(f.1)
            fontHash = fontHash &+ h.finalize()
        }
        var h = Hasher()
        h.combine(colorHash)
        h.combine(fontHash)
        h.combine(theme.nativeFonts)
        h.combine(theme.isDark)
        return h.finalize()
    }
}
#endif
