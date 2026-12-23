import Foundation

public enum LoomLayerPresentation {
    public typealias Geometry = LayerPresentationPlan.Geometry

    public static func geometry(of layer: LoomHostLayer, at time: TimeInterval = LoomLayerPresentationBridge.mediaTime()) -> Geometry {
        guard let snap = LoomLayerPresentationBridge.snapshot(of: layer, at: time) else {
            return Geometry(position: .zero, bounds: .zero)
        }
        let model = Geometry(position: snap.position, bounds: snap.bounds)
        var geometry = model
        for animation in snap.animations {
            apply(animation, parentTime: snap.localTime, model: model, to: &geometry)
        }
        return geometry
    }

    public static var evaluatesAnimations = false

    public static func shownBounds(of layer: LoomHostLayer, at time: TimeInterval = LoomLayerPresentationBridge.mediaTime()) -> CGRect? {
        evaluatesAnimations ? geometry(of: layer, at: time).bounds : LoomLayerPresentationBridge.presentedBounds(of: layer)
    }

    public static func frame(of layer: LoomHostLayer, in root: LoomHostLayer, through stop: LoomHostLayer? = nil, at time: TimeInterval = LoomLayerPresentationBridge.mediaTime()) -> CGRect? {
        guard let superlayer = LoomLayerPresentationBridge.superlayer(of: layer),
              let ownSnap = LoomLayerPresentationBridge.snapshot(of: layer, at: time) else { return nil }
        let own = geometry(of: layer, at: time)
        let local = LayerPresentationPlan.localPresentedFrame(
            frame: ownSnap.frame,
            modelPosition: ownSnap.position,
            modelBounds: ownSnap.bounds,
            anchorPoint: ownSnap.anchorPoint,
            presented: own
        )
        var rect = LoomLayerPresentationBridge.convert(local, from: superlayer, to: root)
        var current = superlayer
        while !LoomLayerPresentationBridge.isSame(current, root),
              !LoomLayerPresentationBridge.isSame(current, stop),
              let parent = LoomLayerPresentationBridge.superlayer(of: current),
              let snap = LoomLayerPresentationBridge.snapshot(of: current, at: time) {
            let presented = geometry(of: current, at: time)
            let deltas = LayerPresentationPlan.ancestorDeltas(modelPosition: snap.position, modelBounds: snap.bounds, presented: presented)
            if deltas.moved != .zero {
                let delta = LoomLayerPresentationBridge.convertVector(deltas.moved, from: parent, to: root)
                rect.origin.x += delta.x
                rect.origin.y += delta.y
            }
            if deltas.scrolled != .zero {
                let delta = LoomLayerPresentationBridge.convertVector(deltas.scrolled, from: current, to: root)
                rect.origin.x += delta.x
                rect.origin.y += delta.y
            }
            current = parent
        }
        return rect
    }

    private static func planTiming(_ values: LoomLayerPresentationBridge.TimingValues) -> LayerPresentationPlan.Timing {
        LayerPresentationPlan.Timing(
            speed: values.speed,
            beginTime: values.beginTime,
            timeOffset: values.timeOffset,
            duration: values.duration,
            autoreverses: values.autoreverses,
            repeatDuration: values.repeatDuration,
            repeatCount: values.repeatCount,
            fillsBackwards: values.fillsBackwards,
            fillsForwards: values.fillsForwards,
            removedOnCompletion: values.removedOnCompletion
        )
    }

    private static func planValue(_ payload: LoomLayerPresentationBridge.Payload?) -> LayerPresentationPlan.Value? {
        guard let payload else { return nil }
        switch payload {
        case let .scalar(v): return .scalar(v)
        case let .point(v): return .point(v)
        case let .rect(v): return .rect(v)
        }
    }

    private static func eased(_ points: LoomLayerPresentationBridge.ControlPoints?, _ fraction: Double) -> Double {
        guard let points else { return fraction }
        return LoomResidualCurve.bezier(fraction, points.x1, points.y1, points.x2, points.y2)
    }

    private static func apply(_ node: LoomLayerPresentationBridge.AnimationNode, parentTime: Double, inGroup: Bool = false, inherited: Double = 0.25, model: Geometry, to geometry: inout Geometry) {
        switch node {
        case let .group(timing, curve, children):
            guard let active = LayerPresentationPlan.activeTime(planTiming(timing), parentTime: parentTime, inGroup: inGroup, inherited: inherited) else { return }
            let local = curve == nil ? active.time : eased(curve, LayerPresentationPlan.clampedFraction(time: active.time, duration: active.duration)) * active.duration
            for child in children {
                apply(child, parentTime: local, inGroup: true, inherited: active.duration, model: model, to: &geometry)
            }
        case let .spring(timing, path, additive, params, from, to):
            guard let active = LayerPresentationPlan.activeTime(planTiming(timing), parentTime: parentTime, inGroup: inGroup, inherited: inherited) else { return }
            let progress = LoomResidualCurve.spring(mass: params.mass, stiffness: params.stiffness, damping: params.damping, velocity: params.velocity, at: active.time)
            LayerPresentationPlan.blend(from: planValue(from), to: planValue(to), progress: progress, path: path, additive: additive, model: model, into: &geometry)
        case let .basic(timing, path, additive, curve, from, to):
            guard let active = LayerPresentationPlan.activeTime(planTiming(timing), parentTime: parentTime, inGroup: inGroup, inherited: inherited) else { return }
            let fraction = LayerPresentationPlan.clampedFraction(time: active.time, duration: active.duration)
            LayerPresentationPlan.blend(from: planValue(from), to: planValue(to), progress: eased(curve, fraction), path: path, additive: additive, model: model, into: &geometry)
        case let .keyframe(timing, path, additive, curve, values, keyTimes, discrete, curves):
            guard let active = LayerPresentationPlan.activeTime(planTiming(timing), parentTime: parentTime, inGroup: inGroup, inherited: inherited) else { return }
            let fraction = LayerPresentationPlan.clampedFraction(time: active.time, duration: active.duration)
            let progress = eased(curve, fraction)
            guard let segment = LayerPresentationPlan.keyframeSegment(valueCount: values.count, keyTimes: keyTimes, progress: progress, discrete: discrete) else { return }
            var local = segment.progress
            if segment.index != segment.nextIndex, segment.index < curves.count {
                local = eased(curves[segment.index], local)
            }
            LayerPresentationPlan.blend(from: planValue(values[segment.index]), to: planValue(values[segment.nextIndex]), progress: local, path: path, additive: additive, model: model, into: &geometry)
        }
    }
}

extension LoomResidualCurve {
    static func progress(_ a: LoomAnimationObject, elapsed: Double) -> Double {
        guard let node = LoomLayerPresentationBridge.inspect(a) else { return 1 }
        switch node {
        case let .spring(timing, _, _, params, _, _):
            let speed = timing.speed == 0 ? 1 : timing.speed
            let t = max(0, elapsed * speed)
            return t >= params.duration ? 1 : spring(mass: params.mass, stiffness: params.stiffness, damping: params.damping, velocity: params.velocity, at: t)
        case let .basic(timing, _, _, curve, _, _):
            let speed = timing.speed == 0 ? 1 : timing.speed
            let t = max(0, elapsed * speed)
            guard timing.duration > 0 else { return 1 }
            let x = LayerPresentationPlan.clampedFraction(time: t, duration: timing.duration)
            guard let curve else { return x }
            return min(max(bezier(x, curve.x1, curve.y1, curve.x2, curve.y2), 0), 1)
        default:
            return 1
        }
    }

    static func spring(_ s: LoomSpringAnimationObject, _ t: Double) -> Double {
        guard let params = LoomLayerPresentationBridge.springParameters(s) else { return 1 }
        return spring(mass: params.mass, stiffness: params.stiffness, damping: params.damping, velocity: params.velocity, at: t)
    }
}
