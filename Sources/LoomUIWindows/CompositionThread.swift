import Dispatch
import Foundation
import LoomGraphics
import LoomUICore
import UWP

public final class LoomCompositionThread {
    public let compositor: Compositor
    let clock: LoomCompositionClock
    let frames: LoomFrameClock
    let links: LoomWindowFrames
    private(set) lazy var graphics: GraphicsDevice = {
        let device = GraphicsDevice(compositor)
        try! device.observe { [weak self] in self?.redraw() }
        return device
    }()
    private var hosts: [Host] = []
    private let controller: DispatcherQueueController?

    public init() throws {
        controller = try DispatcherQueue.getForCurrentThread() == nil ? CompositionThread.createDispatcherQueue() : nil
        compositor = Compositor()
        clock = LoomCompositionClock(compositor: compositor)
        frames = LoomFrameClock(clock: clock)
        links = LoomWindowFrames(clock: clock)
        if Thread.isMainThread { LoomTransaction.schedule = { DispatchQueue.main.async(execute: $0) } }
    }

    public static func run(milliseconds: Int32) throws {
        try CompositionThread.run(milliseconds, Thread.isMainThread)
    }

    public static func runUntilQuit() throws {
        try CompositionThread.runUntilQuit(Thread.isMainThread)
    }

    public static func quit() throws {
        try CompositionThread.quit()
    }

    private struct Host {
        weak var root: LoomCoreLayer?
    }

    func hosts(_ root: LoomCoreLayer) {
        hosts.removeAll { $0.root == nil }
        hosts.append(Host(root: root))
    }

    private func redraw() {
        for host in hosts {
            if let root = host.root { LoomVisualBacking.redraw(root) }
        }
    }
}
