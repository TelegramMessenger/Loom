import Foundation
import LoomCore

struct LoomHostTextPlan {
    typealias Fill = (rect: CGRect, color: LoomColor)

    let lines: Int
    let backgroundFills: [Fill]
    let lineFills: [[Fill]]
    let fills: [Fill]
    let spoilers: [CGRect]?
    let spoilerMaskBounds: CGRect?
    let decoration: LoomHostTextDecoration?

    func draw(in context: LoomDrawingContext, spoiler: TextBox.SpoilerMode, letters: (Range<Int>) -> Void) {
        guard let decoration else { return drawText(in: context, spoiler: spoiler, letters: letters) }
        decoration.draw(context, spoiler == .only ? .glyphsOnly : .full) {
            drawText(in: context, spoiler: spoiler, letters: letters)
        }
    }

    private func drawText(in context: LoomDrawingContext, spoiler: TextBox.SpoilerMode, letters: (Range<Int>) -> Void) {
        context.saveGState()
        if let spoilers, spoiler == .only {
            context.clip(to: spoilers)
        } else if let spoilers, spoiler == .hidden {
            context.addRects(spoilers)
            context.addRect(spoilerMaskBounds ?? context.boundingBoxOfClipPath)
            context.clip(using: .evenOdd)
        }
        walk(fill: { fill in
            context.setFillColor(fill.color)
            context.fill(fill.rect)
        }, letters: letters)
        context.restoreGState()
    }

    func walk(fill: (Fill) -> Void, letters: (Range<Int>) -> Void) {
        backgroundFills.forEach(fill)
        var first = 0
        for (line, marks) in lineFills.prefix(lines).enumerated() where !marks.isEmpty {
            letters(first ..< line + 1)
            marks.forEach(fill)
            first = line + 1
        }
        if first < lines { letters(first ..< lines) }
        fills.forEach(fill)
    }
}
