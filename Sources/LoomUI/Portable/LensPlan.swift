import Foundation
import LoomCore

struct LoomLensState: Equatable {
    let frame: CGRect
    let progress: CGFloat
    let size: CGSize
    let scale: CGFloat
    let restingTint: LoomColor?
    let sources: [CGRect]

    init?(frame: CGRect, progress: CGFloat, size: CGSize, scale: CGFloat, restingTint: LoomColor?, sources: [CGRect]) {
        guard frame.width.isFinite, frame.height.isFinite, frame.minX.isFinite, frame.minY.isFinite, progress.isFinite, scale.isFinite else { return nil }
        self.frame = frame
        self.progress = min(1, max(0, progress))
        self.size = size
        self.scale = max(1, scale)
        self.restingTint = restingTint
        self.sources = sources
    }

    private var hasArea: Bool { frame.width > 0 && frame.height > 0 }

    var needsSurface: Bool { progress > 0 && hasArea }

    func showsRestingBackdrop(blurRadius: CGFloat) -> Bool { blurRadius > 0 && hasArea }

    func renderBounds(in bounds: CGRect, outset: CGFloat) -> CGRect {
        bounds.union(frame).insetBy(dx: -outset, dy: -outset)
    }
}

struct LoomLensChange {
    let previous: LoomLensState?
    let next: LoomLensState

    var openingFrame: CGRect { previous?.frame ?? next.frame }
    var openingProgress: CGFloat { previous?.progress ?? 0 }
    var openingRestingOpacity: CGFloat { 1 - (previous ?? next).progress }
    var restingOpacity: CGFloat { 1 - next.progress }
}

struct LoomLensStage {
    enum Removal: Equatable {
        case keep
        case now
        case after(TimeInterval)
    }

    private(set) var state: LoomLensState?
    private(set) var generation = 0

    mutating func advance(to next: LoomLensState) -> LoomLensChange? {
        guard next != state else { return nil }
        let change = LoomLensChange(previous: state, next: next)
        state = next
        generation += 1
        return change
    }

    mutating func reset() {
        generation += 1
        state = nil
    }

    func surfaceRemoval(duration: TimeInterval, hasSurface: Bool) -> Removal {
        guard state?.progress == 0 else { return .keep }
        return duration > 0 && hasSurface ? .after(duration) : .now
    }

    func removesSurface(scheduledIn generation: Int) -> Bool {
        self.generation == generation && state?.progress == 0
    }
}

struct LoomLensMask: Equatable {
    static let outset: CGFloat = 128

    let outer: CGRect
    let hole: CGRect
    let cornerRadius: CGFloat

    init(bounds: CGRect, frame: CGRect) {
        outer = bounds.union(frame).insetBy(dx: -Self.outset, dy: -Self.outset)
        hole = frame
        cornerRadius = frame.height / 2
    }
}

struct LoomLensPortalPlacement: Equatable {
    let position: CGPoint
    let magnification: CGFloat

    init(source: CGRect, center: CGPoint, lens: CGRect, progress: CGFloat) {
        magnification = 1 + 0.1 * progress
        position = CGPoint(x: center.x + (source.midX - center.x) * magnification - lens.minX,
                           y: center.y + (source.midY - center.y) * magnification - lens.minY)
    }
}
