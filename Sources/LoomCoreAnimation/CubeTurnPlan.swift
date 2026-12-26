import Foundation

package enum LoomCubeTurnPlan {
    package static let key = "loom.cube"
    package static let fadeKey = "loom.cubeFade"
    package static let samples = 60
    package static let duration = 0.25
    package static let keyTimes = (0...samples).map { Double($0) / Double(samples) }
    private static let fractions = (0..<samples).map { step in
        let midpoint = (Double(step) + 0.5) / Double(samples)
        return CGFloat(LoomAnimationTiming.bezier(0.42, 0, 0.58, 1, midpoint))
    }

    package static func frames<T>(from: CGFloat, to: CGFloat, pose: (CGFloat) -> T) -> [T] {
        fractions.map { pose(from + (to - from) * $0) }
    }
}
