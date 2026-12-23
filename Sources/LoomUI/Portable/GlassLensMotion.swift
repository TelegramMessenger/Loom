import LoomCore

enum GlassLensMotion {
    static func startTime(receipt: Double, replaying: Bool, grid: MetalGlassSegmentedLens.FrameGrid?, timerTime: @autoclosure () -> Double?) -> Double? {
        if replaying { return receipt }
        guard let grid else { return timerTime() }
        let target = grid.target(after: receipt, frames: 0)
        return grid.delivered(target) ? target : nil
    }

    static func spring(centerDelta: Double, from: Double, to: Double) -> MetalGlassSpring {
        if abs(centerDelta) > 1 { return .move }
        if to > from { return .lift }
        if to < from { return .drop }
        return .move
    }
}
