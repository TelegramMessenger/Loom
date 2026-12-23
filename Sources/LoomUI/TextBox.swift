import Foundation
import LoomCore

struct TextInk: Equatable {
    let ref: ColorRef?
    let fallback: String
}

final class TextBox {
    private static let serialLock = NSLock()
    private static var nextSerial: UInt64 = 0
    let serial: UInt64 = {
        TextBox.serialLock.lock()
        defer { TextBox.serialLock.unlock() }
        TextBox.nextSerial &+= 1
        return TextBox.nextSerial
    }()
    let key: TextKey
    let checksHostRegistration: Bool
    let width: CGFloat
    let lines: [LoomShapedLine]
    let origins: [CGPoint]
    let size: CGSize
    var links: [(range: NSRange, target: String)] = []
    var actions: [LoomHostTextAction] = []
    var backgrounds: [(range: NSRange, color: CGColor, ascent: CGFloat, descent: CGFloat, badge: Bool, block: Bool, pad: CGFloat, pill: Bool)] = []
    var string: NSString = ""
    var lineHeight: CGFloat = 0
    var spoilers: [NSRange] = []
    var emojis: [(range: NSRange, id: String)] = []
    var images: [(range: NSRange, image: CGImage)] = []
    var imageScale: CGFloat = 2
    var inks: [TextInk] = []
    var backgroundInks: [ColorRef] = []
    var imageNames: [String] = []
    var paletteIdentity = 0
    var inkColors: [CGColor]?
    var inkVersion = 0
    var hasStrike = false
    var legacyStrikes: [LoomLegacyStrike] = []
    var hiddenBackground = false
    var hostSpans: LoomParsedSpans?
    var quotes: [TextQuote] = []
    var backgroundFills: [(rect: CGRect, color: CGColor)] = []
    var fills: [(rect: CGRect, color: CGColor)] = []
    var hostLineFills: [[(rect: CGRect, color: CGColor)]] = []
    var hostContentFilter: LoomHostTextContentFilter?
    var hostSpoilerRects: [CGRect]?
    var hostSpoilerReveal: (() -> Void)?
    var hostSpoilerColor: CGColor?
    var hostSpoilerMaskBounds: CGRect?
    var hostEmojiRects: [CGRect]?
    var hostInlineMediaTint: CGColor?
    var nativeParagraph: LoomTextKitParagraph?
    var hostDecoration: LoomHostTextDecoration?
    var hostSelectionGeometry: LoomHostTextDecoration.SelectionGeometry?
    var selectionGeometry: LoomHostTextDecoration.SelectionGeometry? { hostDecoration?.selectionGeometry ?? hostSelectionGeometry }
    var usesRectangularSelection = false
    var rastersOnMain: Bool { hostDecoration != nil }

    var themed: Bool { !inks.isEmpty || !backgroundInks.isEmpty || !imageNames.isEmpty || hiddenBackground || !quotes.isEmpty }

    var recolorable: Bool { ((!hasStrike && !usesNativeFont) || inks.isEmpty) && !hiddenBackground && quotes.isEmpty }

    var usedInks: [Int] = []
    var drawnColors: [CGColor?] = []
    var truncationInk: ColorRef?

    var ownsEveryColor: Bool { !inks.isEmpty && emojis.isEmpty && images.isEmpty && quotes.isEmpty && legacyStrikes.isEmpty && key.host == nil }

    private func colors(_ theme: LoomTheme) -> [CGColor?] {
        usedInks.map { theme.color(inks[$0].ref, default: inks[$0].fallback) } + backgroundInks.map { theme.colorOrNil($0) }
    }

    func noteColors(_ text: LoomCoreTextBackend.Label, _ theme: LoomTheme) {
        guard !inks.isEmpty || !backgroundInks.isEmpty else { return }
        var used = Set<Int>()
        if !inks.isEmpty {
            text.collectInks(&used, limit: inks.count)
            if truncated { used.formUnion(inks.indices) }
        }
        usedInks = used.sorted()
        drawnColors = colors(theme)
        truncationInk = key.font.style.flatMap(theme.nativeRichTruncationInk)
    }

    func copyColors(from source: TextBox, theme: LoomTheme) {
        guard !inks.isEmpty || !backgroundInks.isEmpty else { return }
        usedInks = truncated && !inks.isEmpty ? Array(inks.indices) : source.usedInks
        drawnColors = colors(theme)
        truncationInk = key.font.style.flatMap(theme.nativeRichTruncationInk)
    }

    func keepsColors(_ theme: LoomTheme) -> Bool {
        imageNames.isEmpty && quotes.isEmpty && !drawnColors.isEmpty && colors(theme) == drawnColors
            && (!truncated || key.font.style.flatMap(theme.nativeRichTruncationInk) == truncationInk)
    }

    func recolor(_ theme: LoomTheme) {
        guard paletteIdentity != theme.identity else { return }
        paletteIdentity = theme.identity
        guard themed else { return }
        if !inks.isEmpty { inkColors = inks.map { theme.color($0.ref, default: $0.fallback) } }
        if !backgroundInks.isEmpty {
            for i in 0..<min(backgrounds.count, backgroundInks.count) {
                backgrounds[i].color = theme.colorOrNil(backgroundInks[i]) ?? backgrounds[i].color
            }
        }
        if !imageNames.isEmpty {
            for i in 0..<min(images.count, imageNames.count) {
                if let image = theme.images?(imageNames[i]) { images[i].image = image }
            }
        }
        drawnColors = colors(theme)
        inkVersion &+= 1
        inkResolved = false
    }

    enum SpoilerMode {
        case hidden
        case shown
        case only
    }
    var wrapped = false
    var truncated = false
    var truncationSource: LoomShapedLine?
    var rasterized = false
    weak var liveLayer: TextLayer?
    #if (DEBUG || LOOM_BENCH) && os(macOS)
    var canReuseWrappedLines = false
    var gpuiText: GPUITextNote?
    var gpuiPlaced: GPUIText.Placed?
    #endif
    var piece: TextPieceRange?
    var pieceSource: UInt64 = 0

    var glyphInk: CGColor?? = .none
    var inkResolved = false

    static let inkPad = 3

    var hostGlyphInk: CGRect?
    static let inkLock = NSLock()
    var cachedInk: CGRect?
    private var lineInk: [(top: CGFloat, bottom: CGFloat)]?
    private var servingLimit = CGFloat.nan
    var pickerRun: PickerEmojiRaster.Run?

    let usesNativeFont: Bool

    init(key: TextKey, width: CGFloat, lines: [LoomShapedLine], origins: [CGPoint], size: CGSize, usesNativeFont: Bool = false) {
        self.usesNativeFont = usesNativeFont
        self.key = key
        self.checksHostRegistration = key.host != nil || key.hostFallback
        self.width = width
        self.lines = lines
        self.origins = origins
        self.size = size
    }

    func serves(_ w: CGFloat) -> Bool {
        if key.host != nil { return w >= size.width - 0.5 }
        if width == w { return true }
        if size.width <= w && w <= width && (lines.count <= 1 || !truncated || keepsTruncationWhenNarrowed) { return true }
        if w > width, !truncated, quotes.isEmpty, key.firstLineIndent == 0, key.truncation != TextKey.balance, size.width <= w {
            return w < maxServingWidth()
        }
        return false
    }

    private var keepsTruncationWhenNarrowed: Bool {
        key.truncation == 0 && key.firstLineIndent == 0 && quotes.isEmpty
    }

    private func maxServingWidth() -> CGFloat {
        guard lines.count > 1 else { return .greatestFiniteMagnitude }
        let cached = Self.inkLock.withLock { servingLimit }
        if !cached.isNaN { return cached }
        let value = computeServingLimit()
        Self.inkLock.withLock { servingLimit = value }
        return value
    }

    private func computeServingLimit() -> CGFloat {
        var limit = CGFloat.greatestFiniteMagnitude
        let totalLength = string.length
        for i in 0 ..< lines.count - 1 {
            let r0 = lines[i].characterRange
            let r1 = lines[i + 1].characterRange
            let end0 = r0.location + r0.length
            guard end0 > r0.location, end0 <= totalLength, r1.location == end0, r1.length > 0, r1.location + r1.length <= totalLength else {
                return width
            }
            let tail = string.character(at: end0 - 1)
            if tail == 0x0A || tail == 0x0D || tail == 0x2028 || tail == 0x2029 {
                continue
            }
            guard tail == 0x20 else { return width }
            var p = r1.location
            let r1End = r1.location + r1.length
            while p < r1End {
                let c = string.character(at: p)
                if (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) {
                    p += 1
                } else {
                    break
                }
            }
            guard p > r1.location else { return width }
            let next = lines[i + 1]
            if next.mixesDirections, let first = next.directionRuns.first(where: { $0.range.location == r1.location })?.extent, first.minX >= 1 { return width }
            let (x0, x1) = next.offsets(of: NSRange(location: r1.location, length: p - r1.location), in: string)
            guard abs(x0) < 0.5, x1 > x0 else { return width }
            let lineFull = lines[i].metrics.width
            let needed = floor(lineFull + (x1 - x0) - 2)
            if needed < limit { limit = needed }
        }
        return limit
    }

    func smoothFonts(at scale: CGFloat) -> Bool { key.smooth || ((key.host != nil || usesNativeFont || key.font.designName == "app") && scale == 1) }

    var rasterOwner: AnyObject {
        if let host = key.host { return host }
        return self
    }

    private var drawsLineByLine: Bool {
        key.host == nil && piece == nil && inkColors == nil && spoilers.isEmpty && images.isEmpty && quotes.isEmpty && legacyStrikes.isEmpty
            && !underlined && !backgrounds.contains { $0.badge }
    }

    var drawsInBands: Bool {
        drawsLineByLine && !backgrounds.contains { $0.pill || $0.block }
    }

    func inkSpans(reusing known: ArraySlice<(top: CGFloat, bottom: CGFloat)> = []) -> [(top: CGFloat, bottom: CGFloat)] {
        if let cached = Self.inkLock.withLock({ lineInk }) { return cached }
        let spans = Array(known) + zip(lines, origins).dropFirst(known.count).map { inkSpan($0, at: $1) }
        Self.inkLock.withLock { lineInk = spans }
        return spans
    }

    private typealias Background = (range: NSRange, color: CGColor, ascent: CGFloat, descent: CGFloat, badge: Bool, block: Bool, pad: CGFloat, pill: Bool)

    private func sameBackground(_ a: Background, _ b: Background) -> Bool {
        a.range == b.range && a.color == b.color && a.ascent == b.ascent && a.descent == b.descent && a.block == b.block && a.pad == b.pad && a.pill == b.pill
    }

    func continues(_ old: TextBox) -> Bool {
        lines.count > 2 && old.lines.count > 2 && lines[0] === old.lines[0]
    }

    func unchangedHeight(since old: TextBox) -> CGFloat? {
        guard drawsLineByLine, old.drawsLineByLine, usesNativeFont == old.usesNativeFont, key.smooth == old.key.smooth,
              key.font == old.key.font, lineHeight == old.lineHeight else { return nil }
        var kept = 0
        while kept < min(lines.count, old.lines.count), lines[kept] === old.lines[kept], origins[kept] == old.origins[kept] { kept += 1 }
        guard kept > 1, kept < lines.count else { return nil }
        let oldSpans = old.inkSpans(), spans = inkSpans(reusing: oldSpans[..<kept])
        var same = 0
        while same < min(backgrounds.count, old.backgrounds.count), sameBackground(backgrounds[same], old.backgrounds[same]) { same += 1 }
        let changed = backgrounds[same...] + old.backgrounds[same...]
        let earliest = changed.map(\.range.location).min() ?? .max
        func end(_ line: Int) -> Int {
            let range = lines[line].characterRange
            return range.location + range.length
        }
        while kept > 0, end(kept - 1) > earliest { kept -= 1 }
        for background in backgrounds[..<same].reversed() {
            guard kept > 0, NSMaxRange(background.range) >= end(kept - 1) else { break }
            while kept > 0, end(kept - 1) > background.range.location { kept -= 1 }
        }
        guard kept > 1 else { return nil }
        let top = origins[kept - 1].y - lineHeight
        guard (spans[kept...] + oldSpans[kept...]).allSatisfy({ $0.top > top }), changed.allSatisfy({ $0.ascent + TextBox.blockPad * 2 < lineHeight * 2 }) else { return nil }
        return top
    }

    var underlined: Bool {
        if key.underline { return true }
        return !key.spans.isNull && LoomSpans.hasUnderline(key.spans)
    }

    static let codePad: CGFloat = 4
    static let pillPad: CGFloat = 10
    static let badgeTrail: CGFloat = 3
    static let badgeGrow: CGFloat = 2

    func isSpoiler(_ range: NSRange) -> Bool {
        spoilers.contains { NSIntersectionRange($0, range).length > 0 }
    }

    func spoilerRects() -> [CGRect] {
        if let hostSpoilerRects { return hostSpoilerRects }
        return rects(for: spoilers)
    }

    func rects(for ranges: [NSRange]) -> [CGRect] {
        var out: [CGRect] = []
        for i in 0..<lines.count {
            let line = lines[i]
            let lineRange = line.characterRange
            let metrics = line.metrics
            let y = origins[i].y - lineHeight + 2
            let h = lineHeight + ceil(metrics.descent - metrics.leading)
            for sourceRange in ranges {
                let range = NSIntersectionRange(sourceRange, lineRange)
                guard range.length > 0 else { continue }
                for span in visualSpans(range, in: line) {
                    out.append(CGRect(x: span.lowerBound + origins[i].x, y: y, width: span.upperBound - span.lowerBound, height: h))
                }
            }
        }
        return out
    }

    func emojiRects() -> [(rect: CGRect, id: String, spoiler: Bool)] {
        if let hostEmojiRects {
            return zip(hostEmojiRects, emojis).map { rect, emoji in
                let center = CGRect(x: rect.midX, y: rect.midY, width: 1, height: 1)
                return (rect, emoji.id, hostSpoilerRects?.contains { $0.intersects(center) } == true)
            }
        }
        let rects = embeddedRects(emojis.map { $0.range })
        return zip(rects, emojis).compactMap { rect, emoji in
            guard let rect else { return nil }
            return (rect, emoji.id, isSpoiler(emoji.range))
        }
    }

    func embeddedRects(_ ranges: [NSRange]) -> [CGRect?] {
        Self.embeddedRects(ranges, lines: lines, origins: origins, truncated: truncated)
    }

    static func embeddedRects(_ ranges: [NSRange], lines: [LoomShapedLine], origins: [CGPoint], truncated: Bool = true) -> [CGRect?] {
        var out = [CGRect?](repeating: nil, count: ranges.count)
        for (line, origin) in zip(lines, origins) {
            let lineRange = line.characterRange
            let pending = ranges.indices.filter { out[$0] == nil && NSIntersectionRange(lineRange, ranges[$0]) == ranges[$0] }
            guard !pending.isEmpty else { continue }
            let metrics = line.metrics
            let ascent = metrics.ascent, descent = metrics.descent
            for (n, extent) in zip(pending, line.glyphExtents(of: pending.map { ranges[$0] })) {
                let start = ranges[n].location, end = NSMaxRange(ranges[n])
                var secondary: CGFloat = 0
                if extent == nil || lineRange.location != start, truncated || (extent?.minX ?? 0) <= 0 {
                    let caret = line.caret(at: start)
                    if lineRange.location != start, caret.primary == 0 { continue }
                    secondary = caret.secondary
                }
                let left: CGFloat, right: CGFloat
                if let extent {
                    left = floor(extent.minX)
                    right = ceil(extent.maxX)
                } else {
                    left = floor(secondary)
                    right = ceil(line.caret(at: end).secondary)
                }
                guard abs(right - left) < 200 else { continue }
                var width = floor(abs(right - left))
                if Int(width) % 2 != 0 { width += 1 }
                let rect = CGRect(x: floor(min(left, right)) + 1, y: floor(descent - (ascent + descent)), width: width, height: ceil(ascent + descent)).insetBy(dx: -2, dy: -2)
                out[n] = rect.offsetBy(dx: floor(origin.x), dy: origin.y)
            }
        }
        return out
    }

    func spoiler(at p: CGPoint) -> Bool {
        spoilerRects().contains { $0.contains(p) }
    }

    private func backgroundLineEnds() -> [Int]? {
        guard lines.count > 1, backgrounds.count > 1 else { return nil }
        var ends: [Int] = []
        ends.reserveCapacity(lines.count)
        for line in lines {
            let range = line.characterRange
            guard range.location >= (ends.last ?? 0), range.length >= 0, range.length <= Int.max - range.location else { return nil }
            ends.append(range.location + range.length)
        }
        return ends
    }

    private func backgroundLines(for range: NSRange, ends: [Int]?) -> Range<Int> {
        guard let ends else { return lines.indices }
        var low = 0, high = ends.count
        while low < high {
            let mid = low + (high - low) / 2
            if ends[mid] <= range.location { low = mid + 1 } else { high = mid }
        }
        var upper = low
        while upper < ends.count {
            upper += 1
            if ends[upper - 1] >= NSMaxRange(range) { break }
        }
        return low..<upper
    }

    enum BackgroundFigure {
        case rounded(CGRect, radius: CGFloat)
        case pill(CGRect)
        case block([CGRect])
    }

    func backgroundFigures(within visible: ClosedRange<CGFloat>? = nil) -> [(figure: BackgroundFigure, color: CGColor)] {
        guard !backgrounds.isEmpty else { return [] }
        var figures: [(figure: BackgroundFigure, color: CGColor)] = []
        let ends = backgroundLineEnds()
        var blocks: [(range: NSRange, color: CGColor, ascent: CGFloat, descent: CGFloat)] = []
        for bg in backgrounds {
            if bg.pill {
                figures += pillRects(bg.range, pad: bg.pad, ends: ends).map { (.pill($0), bg.color) }
                continue
            }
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
            for i in backgroundLines(for: bg.range, ends: ends) {
                let line = lines[i]
                let r = line.characterRange
                let lo = max(bg.range.location, r.location), hi = min(bg.range.location + bg.range.length, r.location + r.length)
                guard lo < hi else { continue }
                let o = origins[i]
                if bg.badge {
                    let metrics = line.metrics
                    let spans = visualSpans(NSRange(location: lo, length: hi - lo), in: line)
                    let x0 = o.x + spans[0].lowerBound
                    let x1 = o.x + spans[spans.count - 1].upperBound + (hi == NSMaxRange(bg.range) ? TextBox.badgeTrail : 0)
                    let lineHeight = metrics.ascent + metrics.descent + metrics.leading + TextBox.badgeGrow
                    let glyphCenter = o.y - (bg.ascent - bg.descent) / 2
                    let rect = CGRect(x: x0, y: glyphCenter - lineHeight / 2, width: x1 - x0, height: lineHeight)
                    figures.append((.rounded(rect, radius: rect.height / 2), bg.color))
                    continue
                }
                if let visible, o.y + bg.descent + 1 < visible.lowerBound || o.y - bg.ascent - 1 > visible.upperBound { continue }
                let part = NSRange(location: lo, length: hi - lo)
                let spans = bg.pad == 0 ? highlightSpans(part, in: line) : visualSpans(part, in: line)
                let x0 = o.x + spans[0].lowerBound - (lo == bg.range.location ? bg.pad : 0)
                let x1 = o.x + spans[spans.count - 1].upperBound
                let rect = CGRect(x: max(0, x0), y: o.y - bg.ascent - 1, width: x1 - max(0, x0), height: bg.ascent + bg.descent + 2)
                figures.append((.rounded(rect, radius: min(4, rect.height / 2)), bg.color))
            }
        }
        for block in blocks {
            figures.append((.block(blockRects(block.range, ascent: block.ascent, descent: block.descent, ends: ends)), block.color))
        }
        return figures
    }

    static let blockPad: CGFloat = 5
    static let blockMerge: CGFloat = 40
    static let blockInnerRadius: CGFloat = 5

    func pillRects(_ range: NSRange, pad: CGFloat, ends: [Int]? = nil) -> [CGRect] {
        let glyphHeight = floor(lineHeight)
        let spacing = floor(glyphHeight * 0.12)
        var rects: [CGRect] = []
        for i in backgroundLines(for: range, ends: ends ?? backgroundLineEnds()) {
            let line = lines[i]
            let r = line.characterRange
            let lo = max(range.location, r.location), hi = min(NSMaxRange(range), r.location + r.length)
            guard lo < hi else { continue }
            let o = origins[i]
            let (x0, x1) = horizontalSpan(of: line, at: o, from: lo, to: hi)
            let w = ceil(max(0, x1 - x0)) + pad * 2
            let top = o.y - (glyphHeight - spacing * 2) - 2
            rects.append(CGRect(x: (x0 + x1) / 2 - w / 2, y: top, width: w, height: glyphHeight + 5))
        }
        return rects
    }

    private func horizontalSpan(of line: LoomShapedLine, at origin: CGPoint, from lo: Int, to hi: Int) -> (CGFloat, CGFloat) {
        let spans = visualSpans(NSRange(location: lo, length: hi - lo), in: line)
        return (origin.x + max(0, spans[0].lowerBound), origin.x + min(line.metrics.inkWidth, spans[spans.count - 1].upperBound))
    }

    private func blockRects(_ range: NSRange, ascent: CGFloat, descent: CGFloat, ends: [Int]?) -> [CGRect] {
        let height = floor(ascent + descent)
        let top = floor(ascent) - 2
        var rects: [CGRect] = []
        for i in backgroundLines(for: range, ends: ends) {
            let line = lines[i]
            let r = line.characterRange
            let lo = max(range.location, r.location), hi = min(NSMaxRange(range), r.location + r.length)
            guard lo < hi else { continue }
            let o = origins[i]
            let (x0, x1) = horizontalSpan(of: line, at: o, from: lo, to: hi)
            rects.append(CGRect(x: x0, y: o.y - top, width: max(0, x1 - x0), height: height))
        }
        return TextBox.blockShape(rects)
    }

    static func blockShape(_ lines: [CGRect]) -> [CGRect] {
        var rects = lines
        guard !rects.isEmpty else { return [] }
        let order = rects.indices.sorted { rects[$0].width > rects[$1].width }
        for index in order {
            for j in [index - 1, index + 1] where j >= 0 && j < rects.count {
                if abs(rects[j].width - rects[index].width) < blockMerge {
                    rects[j].size.width = max(rects[j].width, rects[index].width)
                }
            }
        }
        return rects.map { rect in
            CGRect(x: rect.minX - blockPad, y: rect.minY + floor((rect.height - (rect.height + blockPad)) / 2), width: rect.width + blockPad * 2, height: rect.height + blockPad)
        }
    }

    func link(at p: CGPoint) -> String? {
        linkHit(at: p)?.target
    }

    func linkHit(at p: CGPoint) -> (target: String, frame: CGRect, range: NSRange?, header: String?)? {
        for quote in quotes {
            if let target = quote.link, let frame = quote.headerFrame, frame.contains(p) { return (target, frame, nil, quote.headerText) }
        }
        guard !links.isEmpty else { return nil }
        for (line, o) in zip(lines, origins) {
            let metrics = line.metrics
            let w = metrics.width, ascent = metrics.ascent, descent = metrics.descent
            guard p.y >= o.y - ascent, p.y <= o.y + descent, p.x >= o.x, p.x <= o.x + w else { continue }
            let r = line.characterRange
            for link in links where link.range.location >= 0 && link.range.length > 0 && link.range.length <= string.length - link.range.location {
                let lo = max(link.range.location, r.location), hi = min(link.range.location + link.range.length, r.location + r.length)
                guard lo < hi else { continue }
                for span in visualSpans(NSRange(location: lo, length: hi - lo), in: line) {
                    let frame = CGRect(x: o.x + span.lowerBound, y: o.y - ascent, width: span.upperBound - span.lowerBound, height: ascent + descent)
                    if frame.contains(p) { return (link.target, frame, link.range, nil) }
                }
            }
        }
        return nil
    }
}
