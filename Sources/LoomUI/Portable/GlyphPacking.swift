struct GlyphPacking {
    private(set) var cells: [(x: Int, y: Int)] = []
    private(set) var width = 0
    private(set) var height = 0

    init(count: Int, limit: Int, gap: Int = 1, size: (Int) -> (w: Int, h: Int)) {
        var widest = 0, total = 0
        for i in 0..<count {
            let (w, h) = size(i)
            widest = max(widest, w)
            total += (w + gap) * (h + gap)
        }
        let side = min(limit, max(widest + gap, Int(Double(total).squareRoot() * 1.15) + widest))
        cells.reserveCapacity(count)
        var x = 0, y = 0, row = 0
        for i in 0..<count {
            let (w, h) = size(i)
            if x > 0, x + w > side {
                x = 0
                y += row + gap
                row = 0
            }
            cells.append((x, y))
            width = max(width, x + w)
            x += w + gap
            row = max(row, h)
        }
        height = y + row
    }
}
