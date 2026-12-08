#if canImport(CoreText) || os(Windows)
import Foundation
import LoomCore
import LoomGeometry
#if canImport(CoreText)
import LoomPlatform
#endif

package struct LoomTextBase {
    package let font: LoomFont
    package let attributes: LoomTextAttributes
    package let lineHeight: CGFloat
    package let spacing: CGFloat

    package init(_ font: LoomFont) {
        let metrics = LoomTextFont(font)
        self.font = font
        attributes = LoomTextAttributes(font: font)
        lineHeight = metrics.lineHeight
        spacing = metrics.spacing
    }
}

package struct LoomRichString {
    package var string: LoomStyledText
    package var backgrounds: [(range: NSRange, color: LoomCGColor, ascent: CGFloat, descent: CGFloat, badge: Bool, block: Bool, pad: CGFloat)] = []
    package var backgroundInks: [ColorRef] = []
    package var inks: [TextInk] = []
    package var hiddenBackground = false
}

package enum LoomTextShape {
    private struct Content {
        var links: [(range: NSRange, target: String)] = []
        var spoilers: [NSRange] = []
        var emojis: [(range: NSRange, id: String)] = []
        var images: [(range: NSRange, image: LoomCGImage)] = []
        var imageNames: [String] = []
        var backgrounds: [(range: NSRange, color: LoomCGColor, ascent: CGFloat, descent: CGFloat, badge: Bool, block: Bool, pad: CGFloat)] = []
        var backgroundInks: [ColorRef] = []
        var inks: [TextInk] = []
        var hiddenBackground = false
        var legacyStrikes: [LoomLegacyStrike] = []
        var strikes = false

        func fill(_ box: TextBox, theme: LoomTheme, scale: CGFloat, string: LoomStyledText, lineHeight: CGFloat) {
            box.links = links
            box.spoilers = spoilers
            box.emojis = emojis
            box.images = images
            box.imageScale = theme.resolvedImageScale(fallback: scale)
            box.backgrounds = backgrounds
            box.inks = inks
            box.backgroundInks = backgroundInks
            box.imageNames = imageNames
            box.hasStrike = strikes
            box.legacyStrikes = legacyStrikes
            box.hiddenBackground = hiddenBackground
            box.paletteIdentity = theme.identity
            box.string = string.string as NSString
            box.lineHeight = lineHeight
        }
    }

    package static func ink(_ ref: ColorRef?, _ fallback: String, _ inks: inout [TextInk]) -> Int {
        let ink = TextInk(ref: ref, fallback: fallback)
        if let i = inks.firstIndex(of: ink) { return i }
        inks.append(ink)
        return inks.count - 1
    }

    package static func box(_ k: TextKey, width: CGFloat, theme: LoomTheme, base: LoomTextBase, scale: CGFloat) -> TextBox {
        let usesNativeFont = theme.nativeFont(k.font) != nil
        let nativeTruncationInk = usesNativeFont && !k.spans.isNull ? k.font.style.flatMap(theme.nativeRichTruncationInk) : nil
        var attrs = base.attributes
        if usesNativeFont, k.lineLimit == 1, k.align == .start, !k.text.isEmpty,
           k.font.lineHeightBits == 0, k.spans.isNull, k.markdown.isEmpty, k.firstLineIndent == 0, !k.strike, !k.underline {
            let styled = LoomStyledText(k.text, attrs)
            let original = LoomTextShaper(styled).line(from: 0, count: styled.length, offset: 0)
            let truncated = original.trimmedWidth >= width
            var line = original
            if truncated {
                var tokenAttributes = attrs
                tokenAttributes.truncationToken()
                let token = LoomTextShaper.line(LoomStyledText("\u{2026}", tokenAttributes))
                line = original.truncated(to: width, LoomTextTruncation(code: Int(k.truncation)), token: token) ?? token
            }
            let size = CGSize(width: ceil(line.trimmedWidth), height: base.lineHeight + base.spacing)
            let x = line.containsRightToLeft ? line.penOffset(flush: 1, width: size.width) : 0
            let baseline = CGPoint(x: x, y: base.lineHeight - base.spacing * 2)
            let box = TextBox(key: k, width: truncated ? width : .greatestFiniteMagnitude, lines: [line.nativeLine],
                              origins: [baseline], size: size, usesNativeFont: true)
            box.lineHeight = base.lineHeight
            box.string = k.text as NSString
            box.paletteIdentity = theme.identity
            box.truncated = truncated
            box.truncationSource = truncated ? original.nativeLine : nil
            return box
        }
        if k.strike, k.legacyStrike {
            attrs.legacyStrike(base.font)
        } else if k.strike {
            attrs.strike()
        }
        if k.underline { attrs.underline() }
        var content = Content()
        var quoteRanges: [(range: NSRange, quote: LoomQuote)] = []
        var string: LoomStyledText
        if case let .spans(parsed) = k.spans, parsed.isPlain, k.markdown.isEmpty {
            string = LoomStyledText(parsed.string, attrs)
        } else if !k.spans.isNull || k.markdown == LoomRichMarkdown.mode {
            let rich = !k.spans.isNull ? LoomTextMarkup.spanText(k.spans, markdown: k.markdown, boldInk: k.boldInk, linkWeight: k.linkWeight) : LoomRichMarkdown.parse(k.text)
            let built = richString(rich, k, attrs, base.font, theme: theme, scale: scale)
            string = built.string
            content.links = rich.links
            content.spoilers = rich.spoilers
            content.emojis = rich.emojis
            for item in rich.images {
                if let image = theme.images?(item.name) {
                    content.images.append((item.range, image))
                    content.imageNames.append(item.name)
                }
            }
            content.backgrounds = built.backgrounds
            content.backgroundInks = built.backgroundInks
            content.inks = built.inks
            content.hiddenBackground = built.hiddenBackground
            quoteRanges = rich.quotes
        } else if !k.markdown.isEmpty, LoomMarkdown.needsParsing(k.text, bold: k.markdown != LoomMarkdown.linksOnly) {
            let md = LoomMarkdown.parse(k.text, bold: k.markdown != LoomMarkdown.linksOnly)
            let rich = LoomStyledTextBuilder(md.string, attrs)
            if !md.bold.isEmpty {
                var spec = k.font
                spec.weight = k.markdown
                let bold = theme.font(spec)
                for r in md.bold { rich.setFont(bold, in: r) }
            }
            if !k.linkWeight.isEmpty, !md.links.isEmpty {
                var spec = k.font
                spec.weight = k.linkWeight
                let font = theme.font(spec)
                for l in md.links { rich.setFont(font, in: l.range) }
            }
            if !md.links.isEmpty || (k.boldInk != nil && !md.bold.isEmpty) {
                rich.setBaseInk(ink(k.ink, "text", &content.inks), theme.color(k.ink, default: "text"))
                if let boldInk = k.boldInk {
                    let color = theme.color(boldInk, default: "text")
                    let index = ink(boldInk, "text", &content.inks)
                    for r in md.bold { rich.setInk(index, color, in: r) }
                }
                if !md.links.isEmpty {
                    let color = theme.color(.token("link"), default: "accent")
                    let index = ink(.token("link"), "accent", &content.inks)
                    for l in md.links { rich.setInk(index, color, in: l.range) }
                }
            }
            content.links = md.links
            string = rich.text
        } else {
            string = LoomStyledText(k.text, attrs)
        }
        content.strikes = !content.inks.isEmpty && (k.strike || string.length > 0 && string.hasStrike)
        if k.legacyStrike, string.length > 0 {
            content.legacyStrikes = LoomLegacyStrike.extract(&string, base: base.font)
        }
        let css = k.font.lineHeightBits != 0 ? k.font.lineHeight(pointSize: base.font.pointSize) : nil
        let baselines = LoomTextBaselines(cssLineHeight: css, lineHeight: base.lineHeight, spacing: base.spacing, font: base.font)
        let lineHeight = baselines.lineHeight
        let spacing = baselines.spacing
        let firstLineIndent = min(k.firstLineIndent, max(0, width - 1))
        if quoteRanges.isEmpty, CGFloat(string.length) * base.font.pointSize * 0.12 <= width - firstLineIndent, !string.string.contains("\n") {
            let line = LoomTextShaper.line(string)
            let occupied = line.trimmedWidth + firstLineIndent
            if occupied <= width {
                let free = ceil(occupied) - occupied
                let trailing = k.align == .end || (k.naturalAlignment && line.containsRightToLeft)
                let x = firstLineIndent + (k.align == .center ? free / 2 : (trailing ? free : 0))
                let cacheWidth = firstLineIndent == k.firstLineIndent ? CGFloat.greatestFiniteMagnitude : width
                let box = TextBox(key: k, width: cacheWidth, lines: [line.nativeLine], origins: [CGPoint(x: x, y: baselines.baseline(0))], size: CGSize(width: ceil(occupied), height: lineHeight + spacing), usesNativeFont: usesNativeFont)
                content.fill(box, theme: theme, scale: scale, string: string, lineHeight: lineHeight)
                return box
            }
        }
        let shaper = LoomTextShaper(string)
        let length = string.length
        var lines: [LoomNativeTextLine] = []
        var origins: [CGPoint] = []
        var truncated = false
        var truncationSource: LoomNativeTextLine?
        var maxW: CGFloat = 0
        var y: CGFloat = 0
        let limit = k.lineLimit > 0 ? k.lineLimit : (k.truncates ? 1 : Int.max)
        var quoteBoxes: [TextQuote] = []
        if !quoteRanges.isEmpty {
            var ellipsis = attrs
            ellipsis.truncationToken()
            let q = LoomQuoteLayout.lines(shaper, length: length, width: width, limit: limit, quotes: quoteRanges, lineHeight: lineHeight, spacing: spacing, truncation: Int(k.truncation), ellipsis: ellipsis)
            lines = q.lines
            origins = q.origins
            maxW = q.width
            y = q.height
            truncated = q.truncated
            truncationSource = q.source
            quoteBoxes = q.rects.map { r in
                let quote = quoteRanges[r.quote].quote
                return TextQuote(frame: r.frame, color: theme.color(quote.color, default: "accent"), secondary: quote.secondary.map { theme.color($0, default: "accent") }, tertiary: quote.tertiary.map { theme.color($0, default: "accent") }, icon: quote.icon.flatMap { theme.images?($0) })
            }
        } else {
            let wrapped = LoomTextWrap.wrap(shaper, length: length, width: width, limit: limit, firstLineIndent: firstLineIndent, balance: k.truncation == TextKey.balance,
                                            truncation: LoomTextTruncation(code: Int(k.truncation)), baselines: baselines) { start, lineWidth in
                var tokenAttributes = attrs
                if usesNativeFont && (!content.inks.isEmpty || nativeTruncationInk != nil) {
                    let index: Int
                    if let nativeTruncationInk {
                        index = ink(nativeTruncationInk, "text", &content.inks)
                    } else {
                        let cluster = max(1, shaper.clusterCount(from: start, width: lineWidth))
                        index = string.ink(near: min(length - 1, start + cluster - 1))
                    }
                    tokenAttributes.ink(index, theme.color(content.inks[index].ref, default: content.inks[index].fallback))
                }
                tokenAttributes.truncationToken()
                return LoomTextShaper.line(LoomStyledText("\u{2026}", tokenAttributes))
            }
            lines = wrapped.lines
            origins = wrapped.origins
            maxW = wrapped.width
            y = wrapped.height
            truncated = wrapped.truncated
            truncationSource = wrapped.truncationSource
        }
        if lines.isEmpty { y = lineHeight + spacing }
        let size = CGSize(width: ceil(maxW), height: y)
        if (k.align != .start || k.naturalAlignment), quoteBoxes.isEmpty {
            LoomTextWrap.align(lines, origins: &origins, width: size.width, center: k.align == .center, rightToLeftOnly: k.naturalAlignment)
        }
        let box = TextBox(key: k, width: width, lines: lines, origins: origins, size: size, usesNativeFont: usesNativeFont)
        content.fill(box, theme: theme, scale: scale, string: string, lineHeight: lineHeight)
        box.wrapped = true
        box.truncated = truncated
        box.truncationSource = truncationSource
        box.quotes = quoteBoxes
        return box
    }

    package static func richString(_ rich: LoomRichText, _ k: TextKey, _ attrs: LoomTextAttributes, _ baseFont: LoomFont, theme: LoomTheme, scale: CGFloat) -> LoomRichString {
        let out = LoomStyledTextBuilder(rich.string, attrs)
        var result = LoomRichString(string: out.text)
        let colored = rich.runs.contains { $0.color != nil || $0.link != nil || $0.emoji != nil || $0.image != nil }
        if colored {
            out.setBaseInk(ink(k.ink, "text", &result.inks), theme.color(k.ink, default: "text"))
        }
        for run in rich.runs where NSMaxRange(run.range) <= out.length {
            var font = baseFont
            if run.weight != nil || run.mono || run.size != nil || run.code {
                var spec = k.font
                if let w = run.weight { spec.weight = w }
                if run.mono { spec.monospaced = true; spec.digits = nil }
                if let size = run.size { spec.size = CGFloat(size) } else if run.code { spec.size = max(1, (spec.size ?? theme.font(k.font).pointSize) - 1) }
                font = theme.font(spec)
            }
            if run.rounded { font = rounded(font) }
            if run.italic { font = italic(font) }
            if font !== baseFont { out.setFont(font, in: run.range) }
            if let name = run.image {
                out.hide(run.range)
                if let image = theme.images?(name) {
                    out.setKern(CGFloat(image.width) / theme.resolvedImageScale(fallback: scale) - out.width(of: run.range), in: run.range)
                }
            } else if run.emoji != nil {
                out.hide(run.range)
            } else if let c = run.color {
                out.setInk(ink(c, "text", &result.inks), theme.color(c, default: "text"), in: run.range)
            } else if run.link != nil {
                out.setInk(ink(.token("link"), "accent", &result.inks), theme.color(.token("link"), default: "accent"), in: run.range)
            }
            if run.strike { out.strike(run.range) }
            if run.underline { out.underline(run.range) }
            if let bg = run.background, !bg.isLiteral, (theme.colorOrNil(bg)?.alpha ?? 0) == 0 { result.hiddenBackground = true }
            if let bg = run.background, let color = theme.colorOrNil(bg), color.alpha > 0 {
                let pad = run.backgroundPadding.map { CGFloat($0) } ?? TextBox.codePad
                result.backgrounds.append((run.range, color, LoomTextFont(font).ascent, LoomTextFont(font).descent, run.badge, run.block, pad))
                result.backgroundInks.append(bg)
                if run.badge || run.block || pad == 0 { continue }
                let last = NSRange(location: NSMaxRange(run.range) - 1, length: 1)
                out.setKern(pad, in: last)
                if run.location > 0 {
                    let before = NSRange(location: run.location - 1, length: 1)
                    out.setKern(out.kern(at: before.location) + pad, in: before)
                }
            }
        }
        result.string = out.text
        return result
    }

#if canImport(CoreText)
    private static func rounded(_ font: LoomFont) -> LoomFont {
        guard #available(macOS 10.15, *), let descriptor = font.fontDescriptor.withDesign(.rounded) else { return font }
        return LoomTheme.font(descriptor: descriptor, size: font.pointSize) ?? font
    }

    private static func italic(_ font: LoomFont) -> LoomFont {
        let traits = font.fontDescriptor
        let descriptor: LoomFontDescriptor? = traits.withSymbolicTraits(traits.symbolicTraits.union(.italic))
        return descriptor.flatMap { LoomTheme.font(descriptor: $0, size: font.pointSize) } ?? font
    }
#else
    private static func rounded(_ font: LoomFont) -> LoomFont {
        font.withDesign("rounded") ?? font
    }

    private static func italic(_ font: LoomFont) -> LoomFont {
        font.withItalic()
    }
#endif
}

#if canImport(CoreText)
extension LoomLegacyStrike {
    package static let key = LoomTextKeys.legacyStrike

    package static func extract(_ text: inout LoomStyledText, base: LoomFont) -> [LoomLegacyStrike] {
        let string = text.ns
        let all = NSRange(location: 0, length: string.length)
        var found = false
        string.enumerateAttributes(in: all, options: []) { attributes, _, stop in
            if attributes[.strikethroughStyle] != nil || attributes[key] != nil {
                found = true
                stop.pointee = true
            }
        }
        guard found else { return [] }
        let out = string.mutableCopy() as! NSMutableAttributedString
        out.enumerateAttributes(in: all, options: []) { attributes, range, _ in
            guard attributes[.strikethroughStyle] != nil || attributes[key] != nil else { return }
            out.removeAttribute(.strikethroughStyle, range: range)
            out.addAttribute(key, value: NSNumber(value: Double(LoomTextFont(attributes[.font] as? LoomFont ?? base).capHeight)), range: range)
        }
        var strikes: [LoomLegacyStrike] = []
        out.enumerateAttributes(in: all, options: []) { attributes, range, _ in
            guard let cap = attributes[key] as? NSNumber else { return }
            strikes.append(LoomLegacyStrike(range: range, cap: CGFloat(cap.doubleValue), ink: attributes[LoomTextKeys.ink] as? Int, color: color(attributes[.foregroundColor])))
        }
        text = LoomStyledText(out)
        return strikes
    }

    private static func color(_ value: Any?) -> LoomCGColor? {
        guard let value else { return nil }
        if let value = value as? LoomColor { return value.cgColor }
        if CFGetTypeID(value as CFTypeRef) == LoomCGColor.typeID { return (value as! LoomCGColor) }
        return nil
    }
}
#else
extension LoomLegacyStrike {
    package static func extract(_ text: inout LoomStyledText, base: LoomFont) -> [LoomLegacyStrike] {
        guard text.spans.contains(where: { $0.style.strike || $0.style.legacyStrike != nil }) else { return [] }
        var spans = text.spans
        var strikes: [LoomLegacyStrike] = []
        var pending: (start: Int, end: Int, style: LoomTextStyle)?
        func close() {
            guard let run = pending else { return }
            var color: LoomCGColor?
            if case let .color(c) = run.style.ink { color = c }
            strikes.append(LoomLegacyStrike(range: NSRange(location: run.start, length: run.end - run.start), cap: run.style.legacyStrike ?? 0, ink: run.style.inkIndex, color: color))
            pending = nil
        }
        for i in spans.indices {
            guard spans[i].style.strike || spans[i].style.legacyStrike != nil else {
                close()
                continue
            }
            spans[i].style.strike = false
            spans[i].style.legacyStrike = LoomTextFont(spans[i].style.font).capHeight
            let end = spans[i].start + spans[i].length
            if let run = pending, run.style == spans[i].style, run.end == spans[i].start {
                pending?.end = end
            } else {
                close()
                pending = (spans[i].start, end, spans[i].style)
            }
        }
        close()
        text = LoomStyledText(units: text.units, spans: spans)
        return strikes
    }
}
#endif
#endif
