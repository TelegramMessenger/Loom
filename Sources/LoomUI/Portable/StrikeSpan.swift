import LoomGeometry

struct StrikeSpan: Equatable {
    let start: CGFloat
    let end: CGFloat

    init(start: CGFloat, end: CGFloat, lineEnd: CGFloat, lineWidth: @autoclosure () -> CGFloat) {
        self.start = start.rounded(.down)
        let end = end.rounded(.up)
        self.end = self.start > 0 && end == 0 && lineEnd > 0 ? lineWidth().rounded(.up) : end
    }

    func rect(origin: CGPoint, capHeight: CGFloat) -> CGRect {
        CGRect(x: origin.x + min(start, end), y: origin.y - capHeight / 2, width: abs(end - start), height: 1)
    }
}
