import LoomPlatform
import LoomCore

final class LoomProgrammaticScroll: NSObject, CAAnimationDelegate {
    static let key = "loom.viewport-scroll"

    private weak var layer: ScrollLayer?
    weak var viewportOwner: LoomView?
    let initialOffset: CGFloat
    let initialCorrection: CGFloat
    let viewport: LoomViewportMotion?
    var strips: [LoomCarouselStrip]
    let incomingWindow: LoomCarouselWindow?
    var attachmentReference: CGFloat?
    private let animation: CAPropertyAnimation
    private let track: LoomMotionTrack?
    let start: CFTimeInterval
    private var cleanup: (() -> Void)?
    private var completion: ((Bool) -> Void)?
    private var active = true

    init(layer: ScrollLayer, animation: CAPropertyAnimation, track: LoomMotionTrack?, initialOffset: CGFloat, initialCorrection: CGFloat, start: CFTimeInterval,
         cleanup: @escaping () -> Void, completion: ((Bool) -> Void)?,
         viewport: LoomViewportMotion? = nil, strips: [LoomCarouselStrip] = [], incomingWindow: LoomCarouselWindow? = nil) {
        self.layer = layer
        self.animation = animation
        self.track = track
        self.initialOffset = initialOffset
        self.initialCorrection = initialCorrection
        self.viewport = viewport
        self.strips = strips
        self.incomingWindow = incomingWindow
        self.start = start
        self.cleanup = cleanup
        self.completion = completion
    }

    func endTime(on layer: CALayer) -> CFTimeInterval {
        let begin = layer.animation(forKey: Self.key)?.beginTime ?? layer.convertTime(start, from: nil)
        return begin + (track?.duration ?? animation.duration / Double(animation.speed))
    }

    func attachmentAnimation(keyPath: String, from: CGFloat, to: CGFloat) -> CAPropertyAnimation? {
        guard initialCorrection != 0 else { return nil }
        if let track { return track.animation(keyPath: keyPath, from: from, to: to) }
        return LoomViewportCAAnimation.project(animation, keyPath: keyPath, correction: initialCorrection, from: from, to: to)
    }

    func correction(on layer: CALayer) -> CGFloat {
        guard let sample = attachmentSampler(on: layer) else { return initialCorrection }
        return sample.value(layer.convertTime(CACurrentMediaTime(), from: nil))
    }

    func install() {
        guard let layer else { return }
        add(to: layer.content, reportsCompletion: true)
        if let mirror = layer.mirror { add(to: mirror, reportsCompletion: false) }
        incomingWindow?.install(on: layer)
        for strip in strips { strip.install(animation, at: start, correction: initialCorrection) }
        layer.counterKeys.insert(Self.key)
        if let installed = layer.content.animation(forKey: Self.key) {
            for pin in layer.content.sublayers ?? [] where pin.zPosition == 1 {
                ScrollLayer.counter(installed, key: Self.key, on: pin)
            }
        }
        installIndicator(on: layer)
        layer.refreshAttachmentTracks()
        layer.noteContentMotion()
    }

    func attachmentSampler(on layer: CALayer) -> (begin: CFTimeInterval, end: CFTimeInterval, value: (CFTimeInterval) -> CGFloat)? {
        let begin = (viewport != nil ? layer.animation(forKey: Self.key)?.beginTime : nil) ?? layer.convertTime(start, from: nil)
        if let track {
            guard let local = track.starting(at: begin) else { return nil }
            let correction = initialCorrection
            return (local.begin, local.end, { correction * (1 - local.sample($0)) })
        }
        return LoomViewportCAAnimation.sampler(animation, begin: begin, anchored: viewport != nil)
    }

    func replaceMirror(_ previous: CALayer?, with mirror: CALayer?) {
        incomingWindow?.replaceMirror(previous, with: mirror)
        previous?.removeAnimation(forKey: Self.key)
        if active, let mirror { add(to: mirror, reportsCompletion: false) }
    }

    private func add(to destination: CALayer, reportsCompletion: Bool, using source: CAPropertyAnimation? = nil) {
        guard let copy = (source ?? animation).copy() as? CAPropertyAnimation else { return }
        copy.beginTime = destination.convertTime(start, from: nil)
        copy.delegate = reportsCompletion ? self : nil
        destination.add(copy, forKey: Self.key)
    }

    private func installIndicator(on layer: ScrollLayer) {
        guard layer.indicatorScrollable else { return }
        let initial = layer.knobRect(offset: initialOffset, contentSize: layer.lastContentSize).midY
        let settled = layer.indicator.position.y
        let delta = initial - settled
        let indicator = track?.animation(keyPath: "position", from: delta, to: 0)
            ?? LoomViewportCAAnimation.scaledPosition(animation, by: delta / initialCorrection)
        if let indicator {
            add(to: layer.indicator, reportsCompletion: false, using: indicator)
        }
    }

    func finish(_ finished: Bool, afterRemoving: () -> Void = {}) {
        guard active else { return }
        active = false
        let cleanup = self.cleanup
        self.cleanup = nil
        let completion = self.completion
        self.completion = nil
        if let layer, layer.programmaticScroll === self {
            layer.programmaticScroll = nil
            incomingWindow?.remove(from: layer)
            layer.content.removeAnimation(forKey: Self.key)
            layer.mirror?.removeAnimation(forKey: Self.key)
            layer.indicator.removeAnimation(forKey: Self.key)
            layer.counterKeys.remove(Self.key)
            layer.refreshAttachmentTracks()
            for pin in layer.content.sublayers ?? [] where pin.zPosition == 1 {
                pin.removeAnimation(forKey: ScrollLayer.pinPrefix + Self.key)
            }
            layer.noteContentMotion()
        }
        if !strips.isEmpty {
            let strips = self.strips
            self.strips = []
            for strip in strips { strip.remove() }
            viewportOwner?.releaseCarouselRows(strips.flatMap(\.rows))
        }
        cleanup?()
        afterRemoving()
        completion?(finished)
    }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        if Thread.isMainThread {
            finish(flag)
        } else {
            DispatchQueue.main.async { [weak self] in self?.finish(flag) }
        }
    }
}

extension LoomView {
    func programmaticScrollYieldsToTouch(_ scroll: Element) -> Bool {
        (scroll.renderObject as? ScrollLayer)?.programmaticScroll?.viewport?.continuesUnderUserScroll != true
    }

    public func cancelScrollAnimation(in scroll: Element) {
        guard let layer = scroll.renderObject as? ScrollLayer, let motion = layer.programmaticScroll else { return }
        let shown = visualScrollOffset(of: scroll).y
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        motion.finish(false) { moveScroll(scroll, by: shown - scroll.scrollOffset.y, preservingOffset: true) }
        CATransaction.commit()
    }

    func catchProgrammaticScroll(at point: CGPoint) -> Element? {
        guard activeProgrammaticScrolls > 0, let scroll = layerScrollTarget(at: point, bouncing: true),
              (scroll.renderObject as? ScrollLayer)?.programmaticScroll != nil, programmaticScrollYieldsToTouch(scroll) else { return nil }
        cancelScrollAnimation(in: scroll)
        return scroll
    }

    func programmaticScrollOrigin(_ scroll: Element, _ layer: ScrollLayer) -> CGFloat {
        if layer.programmaticScroll != nil || layer.glideTrack != nil || layer.hasResiduals {
            return visualScrollOffset(of: scroll).y
        }
        return scroll.scrollOffset.y
    }

    func prepareProgrammaticScroll(_ scroll: Element, _ layer: ScrollLayer) {
        cancelPendingMinimalReveal()
        releaseHeldPositionForNavigation(scroll)
        layerScroll?.cancelTracking(scroll)
        layer.cancelReveal()
        layer.dropResiduals()
    }

    func commitProgrammaticDestination(_ offset: CGFloat, for scroll: Element) {
        let target = min(max(0, offset), scroll.maxScrollOffset)
        if target == scroll.scrollOffset.y {
            applyScroll(scroll, preservingOffset: true)
        } else {
            navigateScroll(scroll, by: target - scroll.scrollOffset.y, preservingOffset: true)
        }
        let measured = min(max(0, offset), scroll.maxScrollOffset)
        if measured != scroll.scrollOffset.y {
            navigateScroll(scroll, by: measured - scroll.scrollOffset.y, preservingOffset: true)
        }
    }

    func playProgrammaticScroll(_ scroll: Element, on layer: ScrollLayer, from offset: CGFloat,
                                positionAnimation: (CGFloat) -> CAAnimation,
                                cleanup: @escaping () -> Void = {}, completion: ((Bool) -> Void)?,
                                viewport: LoomViewportMotion? = nil, strips: [LoomCarouselStrip] = [],
                                start: CFTimeInterval? = nil, incomingWindow: LoomCarouselWindow? = nil) {
        let correction = -layer.content.position.y - offset
        func removeTrail() {
            layer.trail = nil
            layer.trailEnd = 0
        }
        guard scroll.renderObject as? ScrollLayer === layer, correction != 0 else {
            removeTrail()
            cleanup()
            completion?(scroll.renderObject as? ScrollLayer === layer)
            return
        }
        let track: LoomMotionTrack?
        let supplied: CAAnimation?
        if let viewport, viewport.curve.coreAnimationFactory == nil {
            track = viewport.track(startingAt: start ?? CACurrentMediaTime())
            supplied = track?.animation(keyPath: "position", from: correction, to: 0)
        } else {
            track = nil
            supplied = positionAnimation(correction)
        }
        guard let animation = supplied?.copy() as? CAPropertyAnimation,
              animation is CABasicAnimation || animation is CAKeyframeAnimation,
              animation.duration.isFinite, animation.duration > 0,
              animation.speed.isFinite, animation.speed > 0 else {
            removeTrail()
            cleanup()
            completion?(false)
            return
        }
        animation.keyPath = "position"
        animation.delegate = nil
        animation.isAdditive = true
        animation.fillMode = .backwards
        animation.isRemovedOnCompletion = true
        animation.repeatCount = 0
        animation.repeatDuration = 0
        animation.autoreverses = false
        animation.timeOffset = 0
        let installsViewportTrack = viewport != nil
        activeProgrammaticScrolls += 1
        if installsViewportTrack { renderer.activeAttachmentPassTracks += 1 }
        let motion = LoomProgrammaticScroll(layer: layer, animation: animation, track: track, initialOffset: offset,
                                           initialCorrection: correction, start: track?.begin ?? start ?? CACurrentMediaTime(),
                                           cleanup: { [weak self, weak layer] in
            if let self {
                self.activeProgrammaticScrolls -= 1
                if installsViewportTrack { self.renderer.activeAttachmentPassTracks -= 1 }
            }
            layer?.trail = nil
            layer?.trailEnd = 0
            cleanup()
        }, completion: completion.map { complete in
            { [weak self] finished in
                if let self { self.performAfterScrollUpdate { complete(finished) } }
                else { complete(finished) }
            }
        }, viewport: viewport, strips: strips, incomingWindow: incomingWindow)
        if installsViewportTrack { motion.viewportOwner = self }
        layer.programmaticScroll = motion
        motion.install()
    }
}
