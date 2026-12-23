import Foundation
import LoomCore

struct LoomResidualMotion: Equatable {
    private(set) var offset: CGPoint
    private(set) var growth: CGSize

    init?(from: CGPoint, to: CGPoint, oldSize: CGSize, newSize: CGSize) {
        offset = CGPoint(x: from.x - to.x, y: from.y - to.y)
        growth = CGSize(width: oldSize.width - newSize.width, height: oldSize.height - newSize.height)
        guard moves || growth.height != 0 || growth.width != 0 else { return nil }
    }

    var moves: Bool { LoomResidualMotion.shows(offset.x) || LoomResidualMotion.shows(offset.y) }
    var changesHeight: Bool { LoomResidualMotion.shows(growth.height) }
    var changesWidth: Bool { LoomResidualMotion.shows(growth.width) }

    mutating func fold(offset earlier: CGPoint, left: CGFloat) {
        offset.x += earlier.x * left
        offset.y += earlier.y * left
    }

    mutating func fold(height earlier: CGFloat, left: CGFloat) {
        growth.height += earlier * left
    }

    mutating func fold(width earlier: CGFloat, left: CGFloat) {
        growth.width += earlier * left
    }

    static func shows(_ change: CGFloat) -> Bool {
        abs(change) > 0.001
    }

    static func elapsed(since begin: Double, now: Double) -> Double {
        begin == 0 ? 0 : now - begin
    }

    static func disturbs(_ path: String?) -> Bool {
        path?.hasPrefix("position") == true || path?.hasPrefix("bounds") == true
    }
}

struct LoomResidualRest: Equatable {
    let left: CGFloat
    let curve: LoomCurve

    init?(progress: Double, duration: Double, speed: Float, elapsed: Double) {
        let left = 1 - progress
        guard left > 0.0005 else { return nil }
        self.left = CGFloat(left)
        curve = LoomCurve(kind: .timing("easeOut"), duration: max(0.02, duration / (speed == 0 ? 1 : Double(speed)) - elapsed), delay: 0)
    }
}
