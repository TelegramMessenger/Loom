import Dispatch
import Foundation
import LoomGraphics
import LoomUICore
import UWP

public final class LoomCompositionThread {
    public let compositor: Compositor
    let clock: LoomCompositionClock
    let frames: LoomFrameClock
    private(set) lazy var graphics = GraphicsDevice(compositor)
    private let controller: DispatcherQueueController?

    public init() throws {
        controller = try DispatcherQueue.getForCurrentThread() == nil ? CompositionThread.createDispatcherQueue() : nil
        compositor = Compositor()
        clock = LoomCompositionClock(compositor: compositor)
        frames = LoomFrameClock(clock: clock)
        if Thread.isMainThread { LoomTransaction.schedule = { DispatchQueue.main.async(execute: $0) } }
    }

    public static func run(milliseconds: Int32) throws {
        try CompositionThread.run(milliseconds, Thread.isMainThread)
    }
}
