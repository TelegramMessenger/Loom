import Foundation
import LoomCore
import LoomGeometry

extension MetalGlassPress {
    static func moved(_ press: MetalGlassPress?, to point: CGPoint, tracking: Bool, size: CGSize, grid: MetalGlassSegmentedLens.FrameGrid?, time: Double) -> MetalGlassPress? {
        if tracking {
            if var held = press, held.pressed {
                held.drag(to: point, time: time)
                return held
            }
            var started = press ?? MetalGlassPress(width: Double(size.width), height: Double(size.height))
            started.frameGrid = grid
            started.press(at: point, time: time)
            return started
        }
        guard var ended = press else { return nil }
        ended.frameGrid = grid
        ended.endPress(at: ended.pointer, time: time)
        return ended
    }

    mutating func shown(at now: Double, grid: MetalGlassSegmentedLens.FrameGrid?) -> State? {
        if let grid, grid.live { follow(grid) }
        let next = state(at: now + (grid?.period ?? 1.0 / 160))
        return next.active ? next : nil
    }
}

extension MetalGlassPress.State {
    func transform(size: CGSize, anchor: CGPoint, rest: LoomTransform3D) -> LoomTransform3D {
        let s = CGFloat(scale)
        let x = (0.5 - anchor.x) * size.width, y = (0.5 - anchor.y) * size.height
        return LoomTransform3D.identity.translatedBy(x: -x, y: -y, z: 0)
            .concatenating(LoomTransform3D.identity.scaledBy(x: s, y: s, z: 1))
            .concatenating(LoomTransform3D.identity.translatedBy(x: x, y: y, z: 0))
            .concatenating(rest)
    }
}
