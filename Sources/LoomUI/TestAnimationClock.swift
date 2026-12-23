#if DEBUG || LOOM_TEST_CLOCK
@MainActor public final class LoomTestAnimationClock {
    private weak var view: LoomView?
    public let framesPerSecond: Int
    public private(set) var frame = 0
    public var time: Double { Double(frame) / Double(framesPerSecond) }

    public init?(view: LoomView, framesPerSecond: Int) {
        guard (1...240).contains(framesPerSecond), !view.committed else { return nil }
        self.view = view
        self.framesPerSecond = framesPerSecond
        let clock = view.frameClock ?? LoomFrameClock(view: view)
        guard !clock.manual else { return nil }
        view.frameClock = clock
        clock.useManualTime(period: 1 / Double(framesPerSecond))
        clock.presentManualFrame(in: view)
    }

    public func advance() {
        guard let view, let clock = view.frameClock else { return }
        clock.flushManualFrame(in: view)
        frame += 1
        clock.presentManualFrame(in: view, at: 1 + time)
    }
}
#endif
