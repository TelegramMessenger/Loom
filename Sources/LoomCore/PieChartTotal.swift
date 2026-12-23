import Foundation

public struct PieChartTotal<Glyph> {
    public struct Cell {
        public let text: String
        public let glyph: Glyph
        public let x: CGFloat
        public let advance: CGFloat
    }

    public let fontSize: CGFloat
    public let cells: [Cell]
    public let size: CGSize

    public init(_ text: String, fontSize: CGFloat, width: CGFloat, digitWidth: CGFloat, height: CGFloat,
         glyph: (_ text: String, _ remaining: CGFloat) -> (glyph: Glyph, width: CGFloat)) {
        var cells: [Cell] = []
        var remaining = width
        var x: CGFloat = 0
        var total: CGFloat = 0
        for character in text {
            let string = String(character)
            let made = glyph(string, remaining)
            let slot = Self.isDigit(string) ? max(made.width, digitWidth) : made.width
            let isSpace = string == " "
            let advance = isSpace ? Self.spaceWidth : made.width
            remaining -= max(slot, 4) - 2
            cells.append(Cell(text: string, glyph: made.glyph, x: x, advance: advance))
            x += advance
            total += isSpace ? Self.spaceWidth : slot
        }
        self.fontSize = fontSize
        self.cells = cells
        size = CGSize(width: total, height: text.isEmpty ? 0 : height)
    }

    private static var spaceWidth: CGFloat { 4 }
    private static func isDigit(_ text: String) -> Bool { Int(text) != nil }

    public var segments: [LoomCounterText.Segment] {
        cells.map { LoomCounterText.Segment(text: $0.text, numeric: Self.isDigit($0.text)) }
    }

    public static func fitting(_ limit: CGFloat, make: (_ fontSize: CGFloat, _ width: CGFloat) -> Self) -> Self {
        var fontSize: CGFloat = 15
        var total = make(fontSize, .greatestFiniteMagnitude)
        while total.size.width > limit && fontSize > 1 {
            fontSize -= 1
            total = make(fontSize, fontSize < 6 ? limit - 4 : .greatestFiniteMagnitude)
        }
        return total
    }
}
