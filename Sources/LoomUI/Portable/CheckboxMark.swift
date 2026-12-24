import Foundation
import LoomCore
import LoomGeometry

struct LoomCheckboxPose: Equatable {
    var opacity: Float
    var transform: LoomTransform3D
}

enum LoomCheckboxTrack: String, CaseIterable {
    case opacity
    case transform
}

protocol LoomCheckboxMark: AnyObject {
    associatedtype Motion

    static var motions: LoomCheckboxMotions<Motion> { get set }
    static func fade(from: Float, to: Float) -> Motion
    static func bounce(from: LoomTransform3D, to: LoomTransform3D) -> Motion

    var pose: LoomCheckboxPose { get set }
    var shownPose: LoomCheckboxPose? { get }
    var isAnimated: Bool { get }
    func plays(_ track: LoomCheckboxTrack) -> Bool
    func play(_ motion: Motion, on track: LoomCheckboxTrack)
    func stop()
}

struct LoomCheckboxMotions<Motion> {
    private struct Pivot: Hashable {
        let x: CGFloat, y: CGFloat
    }

    private var fades: [Bool: Motion] = [:]
    private var bounces: [Pivot: [Bool: Motion]] = [:]

    mutating func fade(on: Bool, make: (Float, Float) -> Motion) -> Motion {
        if let fade = fades[on] { return fade }
        let fade = on ? make(0, 1) : make(1, 0)
        fades[on] = fade
        return fade
    }

    mutating func bounce(on: Bool, pivot: CGPoint, make: (LoomTransform3D, LoomTransform3D) -> Motion) -> Motion {
        let key = Pivot(x: pivot.x, y: pivot.y)
        if let bounce = bounces[key]?[on] { return bounce }
        let hidden = LoomCheckboxMotionPlan.hiddenTransform(pivot: pivot)
        let bounce = on ? make(hidden, .identity) : make(.identity, hidden)
        if bounces[key] == nil, LoomCheckboxMotionPlan.shouldResetCache(currentCount: bounces.count) { bounces.removeAll() }
        bounces[key, default: [:]][on] = bounce
        return bounce
    }
}

struct LoomCheckboxControl {
    private var state = LoomCheckboxState()
    private var hidden = LoomCheckboxMotionPlan.hiddenTransform(pivot: .zero)

    var pose: LoomCheckboxPose { LoomCheckboxPose(opacity: state.opacity, transform: state.selected ? .identity : hidden) }

    static func imageSize(_ frame: CGSize) -> CGSize { frame == .zero ? CGSize(width: 20, height: 20) : frame }

    static func markSize(pixels: (width: Int, height: Int)?, scale: CGFloat, frame: CGSize) -> CGSize {
        pixels.map { CGSize(width: CGFloat($0.width) / scale, height: CGFloat($0.height) / scale) } ?? frame
    }

    mutating func configure<Mark: LoomCheckboxMark>(_ on: Bool, markSize: CGSize, scale: CGFloat, mark: Mark) {
        let pivot = LoomCheckboxMotionPlan.pivot(imageSize: markSize, scale: scale)
        if state.move(pivot: pivot) {
            hidden = LoomCheckboxMotionPlan.hiddenTransform(pivot: pivot)
            if !state.selected, !mark.isAnimated { mark.pose = pose }
        }
        let motion = state.configure(on, isMoving: { Self.isMoving(mark) })
        play(motion, mark)
    }

    mutating func select<Mark: LoomCheckboxMark>(_ on: Bool, animated: Bool, mark: Mark) {
        let motion = state.select(on, animated: animated, isMoving: { Self.isMoving(mark) })
        play(motion, mark)
    }

    mutating func reset<Mark: LoomCheckboxMark>(mark: Mark) {
        state.reset()
        mark.stop()
        mark.pose = pose
    }

    private static func isMoving<Mark: LoomCheckboxMark>(_ mark: Mark) -> Bool {
        LoomCheckboxTrack.allCases.contains(where: mark.plays) && mark.shownPose != nil
    }

    private func play<Mark: LoomCheckboxMark>(_ motion: LoomCheckboxState.Motion?, _ mark: Mark) {
        guard let motion else { return }
        switch motion {
        case .instant:
            mark.stop()
        case .redirect:
            let shown = mark.shownPose ?? mark.pose
            mark.play(Mark.fade(from: shown.opacity, to: pose.opacity), on: .opacity)
            mark.play(Mark.bounce(from: shown.transform, to: pose.transform), on: .transform)
        case .play:
            mark.play(Mark.motions.fade(on: state.selected, make: Mark.fade), on: .opacity)
            mark.play(Mark.motions.bounce(on: state.selected, pivot: state.pivot, make: Mark.bounce), on: .transform)
        }
        mark.pose = pose
    }
}
