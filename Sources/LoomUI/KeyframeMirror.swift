import AppKit
import LoomCore

final class LoomKeyframeMirror {
    let id: String
    weak var target: NSView?
    weak var layer: CALayer?
    let flipped: Bool
    var applied: LoomKeyframes?
    var completion: (() -> Void)?
    let holdsLastFrame: Bool
    let completesWhenCut: Bool

    init(id: String, target: NSView?, layer: CALayer? = nil, flipped: Bool = true, holdsLastFrame: Bool, completesWhenCut: Bool = false, completion: (() -> Void)?) {
        self.id = id
        self.target = target
        self.layer = layer
        self.flipped = flipped
        self.holdsLastFrame = holdsLastFrame
        self.completesWhenCut = completesWhenCut
        self.completion = completion
    }

    var isGone: Bool { target == nil && layer == nil }

    func remove() {
        if let target { LoomKeyframeMirroring.remove(from: target) }
        if let layer { LoomKeyframeMirroring.remove(from: layer) }
    }

    func apply(_ k: LoomKeyframes, maximumDuration: Double, maximumRepeats: Float, maximumBlur: Double, completion: (() -> Void)?) {
        if let target {
            LoomKeyframeMirroring.apply(k, to: target, maximumDuration: maximumDuration, maximumRepeats: maximumRepeats, maximumBlur: maximumBlur, holdsLastFrame: holdsLastFrame, completesWhenCut: completesWhenCut, completion: completion)
        } else if let layer {
            LoomKeyframeMirroring.apply(k, to: layer, flippedParent: flipped, flipped: flipped, maximumDuration: maximumDuration, maximumRepeats: maximumRepeats, maximumBlur: maximumBlur, holdsLastFrame: holdsLastFrame, completesWhenCut: completesWhenCut, completion: completion)
        }
    }
}

public extension CALayer {
    var loomPosition: CGPoint { CGPoint(x: position.x + transform.m41, y: position.y + transform.m42) }

    func stopLoomMotion() {
        for key in animationKeys() ?? [] where key.hasPrefix(LoomKeyframeMirroring.keyPrefix) { removeAnimation(forKey: key) }
    }
}

enum LoomKeyframeMirroring {
    static let keyPrefix = LoomKeyframeMirrorSampling.keyPrefix
    static let maskName = LoomKeyframeMirrorSampling.maskName
    static let transformTracks = LoomKeyframeMirrorSampling.transformTracks
    static let keys = LoomKeyframeMirrorSampling.keys

    static func remove(from view: NSView) {
        guard let layer = view.layer else { return }
        remove(from: layer)
    }

    static func remove(from layer: CALayer) {
        for key in keys { layer.removeAnimation(forKey: key) }
        if layer.mask?.name == maskName { layer.mask = nil }
    }

    static func sample(_ values: [Double], times: [Double]?, at fraction: Double) -> Double {
        LoomKeyframeMirrorSampling.sample(values, times: times, at: fraction)
    }

    @discardableResult
    static func apply(_ k: LoomKeyframes, to view: NSView, maximumDuration: Double, maximumRepeats: Float, maximumBlur: Double = 0, holdsLastFrame: Bool = false, completesWhenCut: Bool = false, completion: (() -> Void)?) -> Bool {
        if view.layer == nil { view.wantsLayer = true }
        guard let layer = view.layer else { return false }
        return apply(k, to: layer, flippedParent: view.superview?.isFlipped ?? false, flipped: view.isFlipped, maximumDuration: maximumDuration, maximumRepeats: maximumRepeats, maximumBlur: maximumBlur, holdsLastFrame: holdsLastFrame, completesWhenCut: completesWhenCut, completion: completion)
    }

    static func hasBlurFilter(_ layer: CALayer) -> Bool {
        layer.filters?.contains { ($0 as? NSObject)?.value(forKey: "name") as? String == "gaussianBlur" } == true
    }

    @discardableResult
    static func apply(_ k: LoomKeyframes, to layer: CALayer, flippedParent flippedSuperview: Bool, flipped: Bool, maximumDuration: Double, maximumRepeats: Float, maximumBlur: Double = 0, holdsLastFrame: Bool = false, completesWhenCut: Bool = false, completion: (() -> Void)?) -> Bool {
        remove(from: layer)
        let duration = LoomKeyframeMirrorSampling.clampedDuration(k.duration, maximum: maximumDuration)
        let timing = LoomKeyframeTiming(k)
        var end = completion.map { done in
            LoomAnimationCompletion { finished in
                if finished || completesWhenCut { done() }
            }
        }
        func make(_ path: String, _ values: [Any], additive: Bool, track: String?, times: [Double]?) -> CAAnimation {
            let a = CAKeyframeAnimation(keyPath: path)
            a.values = values
            if let times, times.count == values.count { a.keyTimes = times.map { NSNumber(value: $0) } }
            a.timingFunctions = timing.functions(for: track, values: values.count)
            a.isAdditive = additive
            a.duration = duration
            a.repeatCount = LoomKeyframeMirrorSampling.clampedRepeats(k.repeatCount, maximum: maximumRepeats)
            a.autoreverses = k.autoreverse
            if a.repeatCount == .infinity { a.isRemovedOnCompletion = false }
            if holdsLastFrame {
                a.isRemovedOnCompletion = false
                a.fillMode = .forwards
            }
            if k.delay > 0 || k.since != nil {
                let start = k.since.map { layer.convertTime($0, from: nil) } ?? layer.convertTime(CACurrentMediaTime(), from: nil)
                a.beginTime = start + LoomKeyframeMirrorSampling.clampedDelay(k.delay, maximum: maximumDuration)
                a.fillMode = holdsLastFrame ? .both : .backwards
            }
            if let delegate = end {
                a.delegate = delegate
                end = nil
            }
            return a
        }
        if let plan = LoomKeyframeMirrorSampling.transformPlan(for: k, flippedSuperview: flippedSuperview) {
            let size = layer.bounds.size
            let center = CGPoint(x: size.width * (0.5 - layer.anchorPoint.x), y: size.height * (0.5 - layer.anchorPoint.y))
            let transforms: [NSValue] = plan.samples.map { sample in
                let sx = CGFloat(sample.scaleX)
                let sy = CGFloat(sample.scaleY)
                let angle = CGFloat(sample.angleRadians)
                var t = CATransform3DMakeTranslation(center.x + CGFloat(sample.x), center.y + CGFloat(sample.y), 0)
                if angle != 0 { t = CATransform3DRotate(t, angle, 0, 0, 1) }
                t = CATransform3DScale(t, sx, sy, 1)
                t = CATransform3DTranslate(t, -center.x, -center.y, 0)
                return NSValue(caTransform3D: CATransform3DConcat(t, layer.transform))
            }
            layer.add(make("transform", transforms, additive: false, track: plan.track, times: plan.times), forKey: keyPrefix + "transform")
        }
        if let opacities = k.values["opacity"] {
            let values = LoomKeyframeMirrorSampling.clampedOpacities(opacities, modelOpacity: Double(layer.opacity))
            layer.add(make("opacity", values.map { NSNumber(value: $0) }, additive: false, track: "opacity", times: k.times), forKey: keyPrefix + "opacity")
        }
        if let radii = k.values["cornerRadius"] {
            let values = LoomKeyframeMirrorSampling.clampedCornerRadii(radii)
            layer.add(make("cornerRadius", values.map { NSNumber(value: $0) }, additive: false, track: "cornerRadius", times: k.times), forKey: keyPrefix + "cornerRadius")
        }
        if let radii = k.values["blur"], maximumBlur > 0 {
            if !hasBlurFilter(layer) { layer.filters = (layer.filters ?? []) + [LoomBlur.filter(0)] }
            let values = LoomKeyframeMirrorSampling.clampedBlurRadii(radii, maximumBlur: maximumBlur)
            layer.add(make(LoomBlur.keyPath, values.map { NSNumber(value: $0) }, additive: false, track: "blur", times: k.times), forKey: keyPrefix + "blur")
        }
        if k.values.keys.contains(where: LoomKeyframes.maskTracks.contains) {
            let down = layer.superlayer.map { layer.convert(CGPoint(x: 0, y: 1), to: $0).y - layer.convert(CGPoint.zero, to: $0).y } ?? (flipped == flippedSuperview ? 1 : -1)
            let maskYSign = LoomKeyframeMirrorSampling.maskYSign(flippedSuperview: flippedSuperview, down: Double(down))
            Renderer.applyKeyframeMask(k, to: layer, name: maskName, ySign: maskYSign) { path, values, additive, track in
                make(path, values, additive: additive, track: track, times: k.times)
            }
            if let mask = layer.mask, mask.name == maskName {
                for track in LoomKeyframes.maskTracks {
                    if let animation = mask.animation(forKey: "loom.kf." + track) {
                        mask.removeAnimation(forKey: "loom.kf." + track)
                        mask.add(animation, forKey: keyPrefix + track)
                    }
                }
            }
        }
        if let end {
            DispatchQueue.main.async { end.animationDidStop(CAAnimation(), finished: true) }
        }
        return true
    }
}

extension LoomView {
    @discardableResult
    public func mirrorKeyframes(of id: String, onto target: NSView, holdsLastFrame: Bool = false, completesWhenCut: Bool = false, completion: (() -> Void)? = nil) -> Bool {
        stopMirroringKeyframes(onto: target)
        let mirror = LoomKeyframeMirror(id: id, target: target, holdsLastFrame: holdsLastFrame, completesWhenCut: completesWhenCut, completion: completion)
        keyframeMirrors.append(mirror)
        sync(mirror)
        return mirror.applied != nil
    }

    @discardableResult
    public func mirrorKeyframes(of id: String, onto layer: CALayer, flipped: Bool = true, holdsLastFrame: Bool = false, completesWhenCut: Bool = false, completion: (() -> Void)? = nil) -> Bool {
        stopMirroringKeyframes(onto: layer)
        let mirror = LoomKeyframeMirror(id: id, target: nil, layer: layer, flipped: flipped, holdsLastFrame: holdsLastFrame, completesWhenCut: completesWhenCut, completion: completion)
        keyframeMirrors.append(mirror)
        sync(mirror)
        return mirror.applied != nil
    }

    public func stopMirroringKeyframes(onto target: NSView) {
        keyframeMirrors.removeAll { mirror in
            guard mirror.target === target || mirror.isGone else { return false }
            mirror.remove()
            return true
        }
    }

    public func stopMirroringKeyframes(onto layer: CALayer) {
        keyframeMirrors.removeAll { mirror in
            guard mirror.layer === layer || mirror.isGone else { return false }
            mirror.remove()
            return true
        }
    }

    public func forgetKeyframeMirrors() {
        keyframeMirrors.removeAll()
    }

    func syncKeyframeMirrors() {
        keyframeMirrors.removeAll { $0.isGone }
        for mirror in keyframeMirrors { sync(mirror) }
    }

    private func sync(_ mirror: LoomKeyframeMirror) {
        guard !mirror.isGone else { return }
        let frames = element(id: mirror.id)?.style.keyframes
        guard frames != mirror.applied else { return }
        mirror.applied = frames
        guard let frames else {
            mirror.remove()
            return
        }
        let completion = mirror.completion
        mirror.completion = nil
        mirror.apply(frames, maximumDuration: renderer.limits.duration, maximumRepeats: renderer.limits.repeats, maximumBlur: Double(renderer.limits.blur), completion: completion)
    }
}
