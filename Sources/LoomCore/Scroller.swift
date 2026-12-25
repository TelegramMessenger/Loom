import Foundation

package struct LoomScroller {
    package static let reach: CGFloat = 12
    package static let shortest: CGFloat = 24
    package static let squeezed: CGFloat = 8
    package static let width: CGFloat = 3
    package static let hoverWidth: CGFloat = 7
    package static let inset: CGFloat = 2
    package static let hold = 1.0
    package static let fade = 0.3

    package let start: CGFloat
    package let track: CGFloat
    package let visible: CGFloat
    package let content: CGFloat

    package init(start: CGFloat, track: CGFloat, visible: CGFloat, content: CGFloat) {
        self.start = start
        self.track = track
        self.visible = visible
        self.content = content
    }

    package var isNeeded: Bool { content > visible + 1 }

    private var end: CGFloat { content - visible }

    package static func strength(after age: Double) -> Double { max(0, min(1, (hold + fade - age) / fade)) }

    package func length(at offset: CGFloat) -> CGFloat {
        let full = min(track, max(Self.shortest, track * visible / content))
        let past = max(0, -offset, offset - end)
        return max(min(full, Self.squeezed), full - past)
    }

    package func position(at offset: CGFloat, length: CGFloat) -> CGFloat {
        start + (track - length) * min(1, max(0, offset / end))
    }

    package func offset(dragging point: CGFloat, grab: CGFloat, length: CGFloat) -> CGFloat {
        min(1, max(0, (point - start - length * grab) / max(1, track - length))) * end
    }
}

package enum LoomScrollerPress: Equatable {
    case holds(grab: CGFloat, moves: Bool)
    case pages(CGFloat)

    package init(at point: CGFloat, knob: CGFloat, length: CGFloat, jumps: Bool, page: CGFloat) {
        if point >= knob, point <= knob + length {
            self = .holds(grab: (point - knob) / length, moves: false)
        } else if jumps {
            self = .holds(grab: 0.5, moves: true)
        } else {
            self = .pages(point < knob ? -page : page)
        }
    }
}
