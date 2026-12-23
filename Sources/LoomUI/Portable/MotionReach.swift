#if DEBUG || LOOM_BENCH || LOOM_PORTABLE
import Foundation

enum LoomMotionTrack: Equatable {
    case inPlace
    case turn
    case scale([CGFloat])
    case position([CGPoint])
    case unknown

    init(path: String, scales: () -> [CGFloat]?, points: () -> [CGPoint]?) {
        switch path {
        case "opacity", "backgroundColor", "borderColor": self = .inPlace
        case "transform.rotation.z", "transform.rotation": self = .turn
        case "transform.scale": self = scales().map { .scale($0) } ?? .unknown
        case "position": self = points().map { .position($0) } ?? .unknown
        default: self = .unknown
        }
    }

    static func curveStaysBetweenItsEnds(_ first: Float, _ second: Float) -> Bool {
        (0 ... 1).contains(first) && (0 ... 1).contains(second)
    }
}

enum LoomMotionReach: Equatable {
    case bounded(scale: CGFloat?, positions: CGRect?)
    case anywhere

    init<Tracks: Sequence>(_ tracks: Tracks) where Tracks.Element == LoomMotionTrack {
        var scale: CGFloat?
        var positions: CGRect?
        for track in tracks {
            switch track {
            case .inPlace:
                continue
            case .turn:
                scale = max(scale ?? 1, 1)
            case let .scale(peaks):
                scale = peaks.reduce(scale ?? 1) { max($0, abs($1)) }
            case let .position(points):
                positions = points.reduce(positions) { $0?.union(CGRect(origin: $1, size: .zero)) ?? CGRect(origin: $1, size: .zero) }
            case .unknown:
                self = .anywhere
                return
            }
        }
        self = .bounded(scale: scale, positions: positions)
    }
}
#endif
