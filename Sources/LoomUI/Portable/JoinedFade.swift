import Foundation
import LoomCore
import LoomCoreAnimation

struct LoomJoinedFade: Equatable {
    let values: [CGFloat]
    let seconds: Double

    init?(_ track: LoomEntranceTrack, textFade: Double) {
        guard textFade > 0, track.property == .opacity, track.from == 0, track.to == nil || track.to == 1, !track.holds,
              case let .timed(boxFade, .plain) = track.motion, boxFade > 0 else { return nil }
        let length = max(boxFade, textFade)
        let steps = max(1, Int((length * 120).rounded(.up)))
        let text = LoomCurve(kind: .timing("easeOut"), duration: textFade, delay: 0)
        values = (0...steps).map { step in
            let time = length * Double(step) / Double(steps)
            return CGFloat(min(1, time / boxFade) * text.progress(at: time))
        }
        seconds = length
    }
}
