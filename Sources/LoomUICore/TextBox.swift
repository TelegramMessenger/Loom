#if canImport(CoreText) || os(Windows)
#if canImport(CoreText)
import CoreText
#endif
import Foundation
import LoomCore
import LoomGeometry

package struct TextQuote {
    package var frame: CGRect
    package var color: LoomCGColor
    package var secondary: LoomCGColor?
    package var tertiary: LoomCGColor?
    package var icon: LoomCGImage?

    package init(frame: CGRect, color: LoomCGColor, secondary: LoomCGColor? = nil, tertiary: LoomCGColor? = nil, icon: LoomCGImage? = nil) {
        self.frame = frame
        self.color = color
        self.secondary = secondary
        self.tertiary = tertiary
        self.icon = icon
    }
}

package struct LoomLegacyStrike: Equatable {
    package let range: NSRange
    package let cap: CGFloat
    package let ink: Int?
    package let color: LoomCGColor?

    package init(range: NSRange, cap: CGFloat, ink: Int?, color: LoomCGColor?) {
        self.range = range
        self.cap = cap
        self.ink = ink
        self.color = color
    }
}

package protocol LoomTextContentFiltering {
    var id: AnyHashable { get }
#if canImport(CoreText)
    func draw(_ run: CTRun, in ctx: LoomCGContext, range: CFRange)
#endif
}

package final class TextBox {
    private static let serialLock = NSLock()
    private static var nextSerial: UInt64 = 0
    package let serial: UInt64 = {
        TextBox.serialLock.lock()
        defer { TextBox.serialLock.unlock() }
        TextBox.nextSerial &+= 1
        return TextBox.nextSerial
    }()
    package let key: TextKey
    package let checksHostRegistration: Bool
    package let width: CGFloat
    package let lines: [LoomNativeTextLine]
    package let origins: [CGPoint]
    package let size: CGSize
    package var links: [(range: NSRange, target: String)] = []
    package var backgrounds: [(range: NSRange, color: LoomCGColor, ascent: CGFloat, descent: CGFloat, badge: Bool, block: Bool, pad: CGFloat)] = []
    package var string: NSString = ""
    package var lineHeight: CGFloat = 0
    package var spoilers: [NSRange] = []
    package var emojis: [(range: NSRange, id: String)] = []
    package var images: [(range: NSRange, image: LoomCGImage)] = []
    package var imageScale: CGFloat = 2
    package var inks: [TextInk] = []
    package var backgroundInks: [ColorRef] = []
    package var imageNames: [String] = []
    package var paletteIdentity = 0
    package var inkColors: [LoomCGColor]?
    package var inkVersion = 0
    package var hasStrike = false
    package var legacyStrikes: [LoomLegacyStrike] = []
    package var hiddenBackground = false
    package var quotes: [TextQuote] = []
    package var backgroundFills: [(rect: CGRect, color: LoomCGColor)] = []
    package var fills: [(rect: CGRect, color: LoomCGColor)] = []
    package var hostLineFills: [[(rect: CGRect, color: LoomCGColor)]] = []
    package var hostContentFilter: (any LoomTextContentFiltering)?
    package var hostSpoilerRects: [CGRect]?
    package var hostSpoilerReveal: (() -> Void)?
    package var hostSpoilerColor: LoomCGColor?
    package var hostSpoilerMaskBounds: CGRect?
    package var hostEmojiRects: [CGRect]?
    package var hostInlineMediaTint: LoomCGColor?
    package var hostDecoration: LoomHostTextDecoration?
    package var hostRollSource: NSAttributedString?
    package var rastersOnMain: Bool { hostDecoration != nil }

    package var themed: Bool { !inks.isEmpty || !backgroundInks.isEmpty || !imageNames.isEmpty || hiddenBackground || !quotes.isEmpty }

    package var recolorable: Bool { ((!hasStrike && !usesNativeFont) || inks.isEmpty) && !hiddenBackground && quotes.isEmpty }

    package enum SpoilerMode {
        case hidden
        case shown
        case only
    }
    package var wrapped = false
    package var truncated = false
    package var truncationSource: LoomNativeTextLine?
    package var rasterized = false
    package weak var liveLayer: AnyObject?

    package var resolvedSingleInk: LoomCGColor?? = .none
    package var inkResolved = false

    package static let inkPad = 3

    package var hostGlyphInk: CGRect?
    package var hostInk: CGRect?

    package let usesNativeFont: Bool

    package init(key: TextKey, width: CGFloat, lines: [LoomNativeTextLine], origins: [CGPoint], size: CGSize, usesNativeFont: Bool = false) {
        self.usesNativeFont = usesNativeFont
        self.key = key
        self.checksHostRegistration = key.host != nil || key.hostFallback
        self.width = width
        self.lines = lines
        self.origins = origins
        self.size = size
    }

    package func serves(_ w: CGFloat) -> Bool {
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
        let lines = textLines
        guard lines.count > 1 else { return .greatestFiniteMagnitude }
        var limit = CGFloat.greatestFiniteMagnitude
        let totalLength = string.length
        for i in 0 ..< lines.count - 1 {
            let r0 = lines[i].range
            let r1 = lines[i + 1].range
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
            let x0 = lines[i + 1].offset(at: r1.location)
            let x1 = lines[i + 1].offset(at: p)
            guard abs(x0) < 0.5, x1 > x0 else { return width }
            let lineFull = lines[i].width
            let needed = floor(lineFull + (x1 - x0) - 2)
            if needed < limit { limit = needed }
        }
        return limit
    }

    package var underlined: Bool {
        if key.underline { return true }
        return !key.spans.isNull && LoomSpans.hasUnderline(key.spans)
    }

    package func smoothFonts(at scale: CGFloat) -> Bool { key.smooth || ((key.host != nil || usesNativeFont) && scale == 1) }

    package var rasterOwner: AnyObject {
        if let host = key.host { return host }
        return self
    }

    package static let codePad: CGFloat = 4
    package static let badgeTrail: CGFloat = 3
    package static let badgeGrow: CGFloat = 2

    package func spoilerRects() -> [CGRect] {
        if let hostSpoilerRects { return hostSpoilerRects }
        return rects(for: spoilers)
    }

    package func rects(for ranges: [NSRange]) -> [CGRect] {
        LoomTextGeometry.rects(for: ranges, lines: textLines, origins: origins, lineHeight: lineHeight)
    }

    package func emojiRects() -> [(rect: CGRect, id: String)] {
        if let hostEmojiRects { return zip(hostEmojiRects, emojis).map { ($0, $1.id) } }
        return zip(embeddedRects(emojis.map { $0.range }), emojis).compactMap { rect, emoji in rect.map { ($0, emoji.id) } }
    }

    package func embeddedRects(_ ranges: [NSRange]) -> [CGRect?] {
        LoomTextGeometry.embeddedRects(ranges, lines: textLines, origins: origins)
    }

    package func spoiler(at p: CGPoint) -> Bool {
        spoilerRects().contains { $0.contains(p) }
    }

    package static let blockInnerRadius: CGFloat = 5

    package func blockRects(_ range: NSRange, ascent: CGFloat, descent: CGFloat) -> [CGRect] {
        LoomTextGeometry.blockRects(range, ascent: ascent, descent: descent, lines: textLines, origins: origins)
    }

    package func link(at p: CGPoint) -> String? {
        guard !links.isEmpty else { return nil }
        return LoomTextGeometry.link(at: p, in: links, lines: textLines, origins: origins)
    }
}

extension TextBox {
#if canImport(CoreText)
    package var textLines: LoomTextLines { LoomTextLines(base: lines) }
#else
    package var textLines: LoomTextLines { lines }
#endif
}
#endif
