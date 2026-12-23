import Foundation

struct LoomShimmerSweep: Equatable {
    var area: CGSize
    var origin: CGPoint
    var band: CGFloat
    var duration: Double
    var isStatic: Bool
    var vertical: Bool

    var frame: CGRect {
        vertical
            ? CGRect(x: -origin.x, y: -origin.y - band, width: area.width, height: band)
            : CGRect(x: -origin.x - band, y: -origin.y, width: band, height: area.height)
    }

    var motion: LoomShimmerMotion {
        let travel = (vertical ? area.height : area.width) + band
        return LoomShimmerMotion(travel: travel, duration: duration, isStatic: isStatic, vertical: vertical)
    }
}

struct LoomShimmerMotion: Hashable {
    var travel: CGFloat
    var duration: Double
    var isStatic: Bool
    var vertical: Bool
}
