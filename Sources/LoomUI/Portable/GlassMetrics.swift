import Foundation
import LoomCore

struct LoomGlassKey: Hashable {
    let dark: Bool
    let tint: [CGFloat]
    var shaped = false
}

struct LoomBlendingGlassRole: Equatable {
    let isBoundary: Bool
    let isBlocked: Bool
    let hasGlass: Bool
    let isInteractive: Bool
    let paintsBetweenMembers: Bool
}

enum LoomGlassMetrics {
    static func metrics(_ size: CGSize) -> (bleed: CGFloat, refraction: CGFloat, refractionHeight: CGFloat) {
        let s = min(size.width, size.height)
        return (s * 0.35, -min(s / 2, 60), min(s / 4, 20))
    }
}
