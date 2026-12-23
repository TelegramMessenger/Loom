import Foundation
import LoomGeometry
import CoreText
import LoomCore

enum PickerEmojiRaster {
    static let size = CGSize(width: 30, height: 33)

    private static let verifiedFont: CTFont? = {
        let line = LoomCoreTextBackend.line("😀", font: .systemFont(ofSize: 26))
        guard let run = (CTLineGetGlyphRuns(line) as? [CTRun])?.first,
              let font = loomRunFont(run) else { return nil }
        guard CTFontCopyPostScriptName(font) as String == ".AppleColorEmojiUI",
              CTFontCopyName(font, kCTFontVersionNameKey) as String? == "22.0d3e2",
              CTFontGetGlyphCount(font) == 3844 else { return nil }
        return font
    }()

    final class Run {
        let font: CTFont
        let glyphs: [CGGlyph]
        let positions: [CGPoint]

        init?(_ line: CTLine) {
            guard let verifiedFont else { return nil }
            let runs = CTLineGetGlyphRuns(line) as NSArray
            guard runs.count == 1 else { return nil }
            let run = runs[0] as! CTRun
            let count = CTRunGetGlyphCount(run)
            guard (1 ... 2).contains(count), CTRunGetTextMatrix(run).isIdentity,
                  let font = loomRunFont(run), CFEqual(font, verifiedFont) else { return nil }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            let range = CFRange(location: 0, length: count)
            CTRunGetGlyphs(run, range, &glyphs)
            CTRunGetPositions(run, range, &positions)
            for index in 0 ..< count {
                guard (136 ... 3843).contains(glyphs[index]), positions[index] == .zero else { return nil }
            }
            self.font = font
            self.glyphs = glyphs
            self.positions = positions
        }
    }

    static func raster(_ box: TextBox, color: CGColor, scale: CGFloat, inset: Insets, width: Int, height: Int, space: CGColorSpace) -> CGImage? {
        guard box.key.font.size == 26, box.size == size,
              scale == 1 || scale == 2, inset == Insets(), box.key.host == nil,
              box.key.spans.isNull, box.key.markdown.isEmpty, !box.key.underline, !box.key.strike,
              box.backgrounds.isEmpty, box.images.isEmpty, box.spoilers.isEmpty, box.quotes.isEmpty,
              box.legacyStrikes.isEmpty, box.inks.isEmpty, !box.key.smooth, box.lines.count == 1, box.origins.first == CGPoint(x: 0, y: 24),
              !box.truncated, box.key.text.count == 1, let run = box.emojiRun() else { return nil }

        let dx = scale == 2 ? 2 : 1
        let dy = scale == 2 ? 5 : 2
        return LoomBitmap.draw(width: width - 2 * dx, height: height - 2 * dy, space: space) { ctx in
            let outset = TextLayer.outset
            ctx.translateBy(x: outset.width * scale - CGFloat(dx), y: CGFloat(height - dy) - outset.height * scale)
            ctx.scaleBy(x: scale, y: -scale)
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            ctx.textPosition = box.origins[0]
            ctx.setFillColor(color)
            if run.glyphs.count == 1 { ctx.setBlendMode(.copy) }
            CTFontDrawGlyphs(run.font, run.glyphs, run.positions, run.glyphs.count, ctx)
        }
    }
}
