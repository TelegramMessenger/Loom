import Dispatch
import Foundation
import LoomUICore
import LoomWindows
import UWP
import WinSDK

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
        _ = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        controller = try DispatcherQueue.getForCurrentThread() == nil ? CompositionThread.createDispatcherQueue() : nil
        compositor = Compositor()
        clock = LoomCompositionClock(compositor: compositor)
        frames = LoomFrameClock(clock: clock)
        links = LoomWindowFrames(clock: clock)
        LoomCoreImage.encodePNG = { [weak self] image in self.flatMap { try? $0.png(of: image) } }
        LoomTransaction.didCommit = { LoomVisualBacking.settle() }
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

    func png(of image: LoomCoreImage) throws -> Data? {
        guard let pixels = try image.drawing.map({ try LoomDrawingReplay.pixels($0, self) }) ?? image.premultipliedBGRA() else { return nil }
        return try Data(ImageCodec.encodePng(pixels, Int32(image.width), Int32(image.height)))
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
        LoomVisualBacking.settle()
    }
}
