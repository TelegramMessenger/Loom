import Foundation
import LoomCoreAnimation
import LoomCoreAnimationCA
import LoomCore

@MainActor public final class LoomLayerAnimator {
    private let frames: LoomScreenFrames
    private let now: () -> Double
    private let renderer: LoomQuartzRenderer
    private let timeline: LoomAnimationTimeline
    private var link: LoomFrameLink?

    public init(frames: LoomScreenFrames = .shared, now: @escaping () -> Double = { LoomHostClock.now }) {
        self.frames = frames
        self.now = now
        let renderer = LoomQuartzRenderer()
        self.renderer = renderer
        timeline = LoomAnimationTimeline(render: renderer.render)
    }

    deinit {
        guard let link else { return }
        if Thread.isMainThread {
            link.invalidate()
        } else {
            DispatchQueue.main.async(execute: DispatchWorkItem { link.invalidate() })
        }
    }

    public var isRunning: Bool { timeline.hasAnimations }

    public func bind(_ target: LoomHostLayer) -> LoomAnimationLayer {
        let layer = timeline.makeLayer(renderer.state(of: target))
        if let previous = renderer.bind(layer, to: target) {
            timeline.remove(previous)
        }
        refresh()
        return layer
    }

    public func remove(_ layer: LoomAnimationLayer) {
        renderer.unbind(layer)
        timeline.remove(layer)
        refresh()
    }

    public func commit(_ changes: (inout LoomAnimationTimeline.Transaction) -> Void) {
        timeline.commit(at: now(), changes)
        refresh()
    }

    private func refresh() {
        guard timeline.hasAnimations else {
            link?.invalidate()
            link = nil
            return
        }
        if link == nil {
            link = frames.link(maxFps: 0) { [weak self] _ in
                guard let self else { return }
                self.timeline.advance(to: self.now())
                self.refresh()
            }
        }
    }
}
