import LoomGraphics
import LoomPlatform
import LoomUICore

final class LoomWindowFrames {
    final class Link: LoomFrameLink {
        fileprivate let handler: (Double, Double) -> Void
        fileprivate private(set) var isValid = true
        private weak var owner: LoomWindowFrames?

        fileprivate init(_ owner: LoomWindowFrames, _ handler: @escaping (Double, Double) -> Void) {
            self.owner = owner
            self.handler = handler
        }

        func invalidate() {
            isValid = false
            owner?.links.removeAll { $0 === self }
        }
    }

    private let clock: LoomCompositionClock
    private var frames: FrameClock?
    private var links: [Link] = []
    private(set) var ticks = 0

    init(clock: LoomCompositionClock) {
        self.clock = clock
        frames = FrameClock { [weak self] frame in self?.tick(frame) }
    }

    deinit {
        try? frames?.close()
    }

    func add(_ handler: @escaping (Double, Double) -> Void) -> Link {
        let link = Link(self, handler)
        links.append(link)
        try! frames?.request(0)
        return link
    }

    private func tick(_ frame: CompositorFrame) {
        guard !links.isEmpty else { return }
        ticks += 1
        let target = clock.media(of: frame)
        let period = frame.period > 0 ? Double(frame.period) / Double(try! CompositorClock.frequency()) : 1.0 / 60
        for link in links where link.isValid { link.handler(target - period, target) }
        LoomTransaction.flush()
        if !links.isEmpty { try! frames?.request(0) }
    }
}
