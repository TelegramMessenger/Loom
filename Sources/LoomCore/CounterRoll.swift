import Foundation
import LoomCoreAnimation

public struct LoomCounterRoll {
    public struct Line: Equatable {
        public let segments: [LoomCounterText.Segment]
        public let offsets: [Double]
        public let advances: [Double]
        public let width: Double
        public let origin: Double

        public init?(segments: [LoomCounterText.Segment], edges: [Double], width: Double, origin: Double) {
            guard edges.count == segments.count + 1 else { return nil }
            self.segments = segments
            offsets = Array(edges.dropLast())
            advances = zip(edges.dropFirst(), edges).map { $0 - $1 }
            self.width = width
            self.origin = origin
        }
    }

    public struct Glyph {
        public let text: String
        public let x: Double
        public let advance: Double
        public let pose: LoomContentPose
    }

    private struct Slide {
        let distance: Double
        let start: Double
    }

    private struct Piece {
        var segment: LoomCounterText.Segment
        var x: Double
        var advance: Double
        var slides: [Slide] = []
        var from = LoomContentPose.rest
        var to = LoomContentPose.rest
        var start = -Double.infinity
    }

    public static let timing = LoomAnimationTiming(kind: .bezier(0.3, 0, 0.2, 1), duration: 0.42, delay: 0)
    public static let travel = 0.6
    public static let minScale = 0.3

    private var line: Line
    private var current: [Piece]
    private var outgoing: [Piece] = []
    private var slides: [Slide] = []
    private var end = -Double.infinity

    public init(_ line: Line) {
        self.line = line
        current = line.segments.indices.map { Self.piece(line, $0) }
    }

    public func isRunning(at time: Double) -> Bool { time < end }

    public func glyphs(at time: Double) -> [Glyph] {
        let shift = Self.shift(slides, time)
        let gone = outgoing.lazy.filter { Self.moves($0, time) }
        return (Array(gone) + current).map { piece in
            Glyph(text: piece.segment.text, x: piece.x + Self.shift(piece.slides, time) + shift, advance: piece.advance, pose: Self.pose(piece, time))
        }
    }

    public mutating func change(to next: Line, reversed: Bool, at time: Double) {
        guard !current.isEmpty else {
            current = next.segments.indices.map { Self.piece(next, $0) }
            line = next
            return
        }
        outgoing.removeAll { !Self.moves($0, time) }
        slides.removeAll { !Self.runs($0.start, time) }
        let dx = line.origin - next.origin
        if dx != 0, abs(dx) <= max(line.width, next.width) { slides.append(Slide(distance: dx, start: time)) }
        let match = LoomCounterText.Match(current.map(\.segment.text), next.segments.map(\.text))
        let grows = LoomCounterText.numericValue(next.segments) >= LoomCounterText.numericValue(line.segments)
        let direction = grows != reversed ? 1.0 : -1.0
        let old = current
        for i in match.removed { leave(old[i], direction, at: time) }
        current = next.segments.indices.map { j in
            let fresh = Self.piece(next, j)
            if let i = match.kept(j) { return Self.moved(old[i], to: fresh, at: time) }
            let returning = outgoing.firstIndex { $0.segment == fresh.segment && abs($0.x - fresh.x) < 0.01 && Self.moves($0, time) }
            if let i = match.replaced(j) {
                if returning == nil, Self.moves(old[i], time) { return Self.moved(old[i], to: fresh, at: time) }
                leave(Self.moved(old[i], to: fresh, at: time, keepsText: true), direction, at: time)
            }
            if let returning { return Self.animated(outgoing.remove(at: returning), to: .rest, at: time) }
            var entering = fresh
            entering.from = Self.pose(direction)
            entering.start = time
            return entering
        }
        line = next
        end = time + Self.timing.duration
    }

    private mutating func leave(_ piece: Piece, _ direction: Double, at time: Double) {
        outgoing.append(Self.animated(piece, to: Self.pose(-direction), at: time))
    }

    private static func piece(_ line: Line, _ i: Int) -> Piece {
        Piece(segment: line.segments[i], x: line.offsets[i], advance: line.advances[i])
    }

    private static func moved(_ piece: Piece, to next: Piece, at time: Double, keepsText: Bool = false) -> Piece {
        var piece = piece
        let centre = piece.x + piece.advance / 2
        if !keepsText { (piece.segment, piece.advance) = (next.segment, next.advance) }
        piece.x = next.x + (next.advance - piece.advance) / 2
        piece.slides.removeAll { !runs($0.start, time) }
        let distance = centre - (piece.x + piece.advance / 2)
        if distance != 0 { piece.slides.append(Slide(distance: distance, start: time)) }
        return piece
    }

    private static func animated(_ piece: Piece, to pose: LoomContentPose, at time: Double) -> Piece {
        var piece = piece
        piece.from = Self.pose(piece, time)
        piece.to = pose
        piece.start = time
        return piece
    }

    private static func pose(_ distance: Double) -> LoomContentPose {
        LoomContentPose(offset: distance * travel, scale: minScale, opacity: 0)
    }

    private static func pose(_ piece: Piece, _ time: Double) -> LoomContentPose {
        piece.from.mixed(piece.to, timing.progress(at: time - piece.start))
    }

    private static func shift(_ slides: [Slide], _ time: Double) -> Double {
        slides.reduce(0) { $0 + $1.distance * (1 - timing.progress(at: time - $1.start)) }
    }

    private static func moves(_ piece: Piece, _ time: Double) -> Bool { runs(piece.start, time) }

    private static func runs(_ start: Double, _ time: Double) -> Bool { time < start + timing.duration }
}
