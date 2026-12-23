import Foundation

public struct LoomSearchFieldIcon: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public let start: CGPoint
        public let end: CGPoint

        public init(from start: CGPoint, to end: CGPoint) {
            self.start = start
            self.end = end
        }
    }

    public static let lineWidth: CGFloat = 1.5
    public static let magnifier = LoomSearchFieldIcon(side: 20, circle: CGRect(x: 4, y: 4, width: 9, height: 9), isSolid: false,
                                                      lines: [Line(from: CGPoint(x: 11.5, y: 11.5), to: CGPoint(x: 15.5, y: 15.5))])
    public static let clear = LoomSearchFieldIcon(side: 16, circle: CGRect(x: 1, y: 1, width: 14, height: 14), isSolid: true,
                                                  lines: [Line(from: CGPoint(x: 5.5, y: 10.5), to: CGPoint(x: 10.5, y: 5.5)), Line(from: CGPoint(x: 10.5, y: 10.5), to: CGPoint(x: 5.5, y: 5.5))])

    public let side: CGFloat
    public let circle: CGRect
    public let isSolid: Bool
    public let lines: [Line]

    public var size: CGSize { CGSize(width: side, height: side) }

    public var flipped: LoomSearchFieldIcon {
        func turned(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: side - p.y) }
        return LoomSearchFieldIcon(side: side, circle: CGRect(x: circle.origin.x, y: side - circle.origin.y - circle.size.height, width: circle.size.width, height: circle.size.height),
                                   isSolid: isSolid, lines: lines.map { Line(from: turned($0.start), to: turned($0.end)) })
    }
}
