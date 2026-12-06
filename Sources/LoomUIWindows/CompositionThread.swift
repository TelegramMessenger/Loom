import LoomGraphics
import UWP

public final class LoomCompositionThread {
    public let compositor: Compositor
    let clock: LoomCompositionClock
    private let controller: DispatcherQueueController?

    public init() throws {
        controller = try DispatcherQueue.getForCurrentThread() == nil ? CompositionThread.createDispatcherQueue() : nil
        compositor = Compositor()
        clock = LoomCompositionClock(compositor: compositor)
    }
}
