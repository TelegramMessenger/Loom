import Foundation
import LoomCore

extension Painter {
    func draw(_ letters: LoomShownLetters, _ e: Element, ink: Ink?, _ c: Canvas, _ inner: CGRect) {
        guard !letters.text.isEmpty else { return }
        func draw(_ ink: Ink?, _ c: Canvas) {
            let content = type.content(e, showing: letters.text, ink: ink), block = type.block(e, content: content, width: inner.width)
            let y = Double(inner.minY) + max(0, Double((inner.height - block.size.height) / 2).rounded())
            drawText(block, c, x: Double(inner.minX), y: y, width: Double(inner.width), align: e.style.textAlign, tint: content.tint)
        }
        if letters.opacity > 0 { draw(ink, c.moved(0, 0, opacity: letters.opacity)) }
        let copyInk = letters.copies.isEmpty ? nil : palette.ink(letters.copyColor, "secondary")
        for copy in letters.copies where copy.opacity > 0 { draw(copyInk, c.moved(0, copy.offset, opacity: copy.opacity)) }
    }
}
