import Foundation
import LoomGeometry
import LoomGraphics
import LoomUICore

public enum LoomTextInk: Equatable {
    case none
    case context
    case color(LoomCGColor)
}

public struct LoomTextStyle: Equatable {
    public var font: LoomDirectWriteFont
    public var ink: LoomTextInk

    public init(font: LoomDirectWriteFont, ink: LoomTextInk = .none) {
        self.font = font
        self.ink = ink
    }
}

public struct LoomTextRun: Equatable {
    public var text: String
    public var style: LoomTextStyle

    public init(text: String, style: LoomTextStyle) {
        self.text = text
        self.style = style
    }
}

public struct LoomTextLine {
    let native: TextLine
    private let runs: [Int32]
    private let glyphs: [Float]
    private let inks: [LoomTextInk]

    public init(_ text: String, style: LoomTextStyle) {
        self.init(runs: [LoomTextRun(text: text, style: style)])
    }

    public init(runs: [LoomTextRun]) {
        let layout = try! FontSystem.createTextLayout(runs.map(\.text).joined())!
        var start: Int32 = 0
        for (tag, run) in runs.enumerated() {
            let length = Int32(run.text.utf16.count)
            guard length > 0 else { continue }
            let font = run.style.font
            try! layout.addSpan(start, length, font.familyName, Float(font.pointSize), font.weight.directWrite, font.isItalic, font.monospacedDigits ? 1 : 0, 0, Int32(tag))
            start += length
        }
        native = try! layout.createLine(0, start)!
        self.runs = try! native.runs()
        glyphs = try! native.glyphs()
        inks = runs.map(\.style.ink)
    }

    public var range: NSRange { NSRange(location: Int(native.start), length: Int(native.length)) }

    public var width: CGFloat { CGFloat(native.width) }

    public var metrics: LoomTextLineMetrics {
        LoomTextLineMetrics(width: width, ascent: CGFloat(native.ascent), descent: CGFloat(native.descent), leading: CGFloat(native.leading))
    }

    public var trailingWhitespaceWidth: CGFloat { CGFloat(native.trailingWhitespaceWidth) }

    public var trimmedWidth: CGFloat { width - trailingWhitespaceWidth }

    public var glyphCount: Int { glyphs.count / 5 }

    public var isLeftToRight: Bool { !containsRightToLeft }

    public var containsRightToLeft: Bool {
        stride(from: 3, to: runs.count, by: 5).contains { runs[$0] & 1 == 1 }
    }

    public func glyphExtent(from start: Int, to end: Int) -> LoomTextExtent? {
        var extent: LoomTextExtent?
        for g in stride(from: 0, to: glyphs.count, by: 5) {
            let index = Int(glyphs[g + 3])
            guard index >= start, index < end else { continue }
            let lo = CGFloat(glyphs[g]), hi = CGFloat(glyphs[g] + glyphs[g + 2])
            extent = extent.map { LoomTextExtent(lower: min($0.lower, lo), upper: max($0.upper, hi)) } ?? LoomTextExtent(lower: lo, upper: hi)
        }
        return extent
    }

    public func draw(in ctx: LoomGraphicsContext) {
        for run in 0..<runs.count / 5 {
            let tag = Int(runs[run * 5 + 4])
            let color: LoomCGColor?
            switch tag < inks.count ? inks[tag] : .none {
            case .none: color = LoomCGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
            case .context: color = nil
            case let .color(ink): color = ink
            }
            ctx.drawGlyphs(of: native, run: run, start: 0, count: 0, color: color)
        }
        ctx.textPosition.x += width
    }
}
