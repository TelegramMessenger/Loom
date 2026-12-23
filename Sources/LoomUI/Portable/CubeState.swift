import Foundation
import LoomCore

struct LoomCubeState {
    var progress: CGFloat
    var direction: CGFloat
    var settle: Bool
    var box: CGRect?

    init?(_ v: Value) {
        guard case let .record(r) = v else { return nil }
        progress = CGFloat(max(0, min(1, r["progress"]?.asDouble ?? 0)))
        direction = r["direction"]?.text == "left" ? -1 : 1
        settle = r["settle"]?.isTruthy ?? false
        if case let .list(b)? = r["box"], b.count == 4, let x = b[0].asDouble, let y = b[1].asDouble, let w = b[2].asDouble, let h = b[3].asDouble, w > 0, h > 0 {
            box = CGRect(x: x, y: y, width: w, height: h)
        }
    }

    func faceOpacity(_ index: Int, at progress: CGFloat) -> Float {
        Float(index == 0 ? 1 - progress : progress)
    }

    func shouldSettle(from previous: CGFloat?) -> Bool {
        settle && previous != nil && previous != progress && (progress == 0 || progress == 1)
    }
}
