import LoomGraphics
import LoomUICore

final class LoomFrameClock {
    private let clock: LoomCompositionClock
    private var frames: FrameClock?
    private var requested: Double?
    private(set) var ticks = 0

    init(clock: LoomCompositionClock) {
        self.clock = clock
        frames = FrameClock { [weak self] frame in self?.tick(frame) }
    }

    deinit {
        try? frames?.close()
    }

    func needsAdvance() {
        request(LoomCACurrentMediaTime())
    }

    private func request(_ media: Double) {
        if let requested, requested <= media { return }
        requested = media
        try! frames?.request(LoomCompositionClock.qpc(atMedia: media))
    }

    private func tick(_ frame: CompositorFrame) {
        requested = nil
        ticks += 1
        let media = clock.media(of: frame)
        LoomCoreLayer.advanceAnimations(to: media)
        guard clock.held == nil, let next = LoomCoreLayer.nextAnimationEvent(after: media) else { return }
        request(next)
    }
}
