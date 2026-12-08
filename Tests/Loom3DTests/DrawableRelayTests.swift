import AppKit
import Metal
import QuartzCore
import XCTest
@testable import Loom3D
import LoomCompiler
import LoomCore
import LoomUI

final class DrawableRelayTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Loom3D.install()
    }

    private func layer(_ metal: Metal3D) -> CAMetalLayer {
        let layer = CAMetalLayer()
        layer.device = metal.device
        layer.pixelFormat = .bgra8Unorm
        layer.maximumDrawableCount = SceneRenderer.framesInFlight
        layer.allowsNextDrawableTimeout = true
        layer.drawableSize = CGSize(width: 64, height: 48)
        return layer
    }

    private func ready(_ take: DrawableRelay3D.Take) -> CAMetalDrawable? {
        if case let .ready(drawable) = take { return drawable }
        return nil
    }

    private func fetching(_ take: DrawableRelay3D.Take) -> Bool {
        if case .fetching = take { return true }
        return false
    }

    func testTheNextDrawableIsFetchedOffTheMainThreadWhileEveryDrawableIsInUse() throws {
        guard let metal = Metal3D.shared() else { throw XCTSkip("Metal unavailable") }
        let layer = layer(metal)
        let relay = DrawableRelay3D()
        XCTAssertNil(ready(relay.take(layer, patience: 0)))
        XCTAssertFalse(fetching(relay.take(layer, patience: 0)), "nothing is fetched before the first frame asks")
        var held = (0..<SceneRenderer.framesInFlight).compactMap { _ in layer.nextDrawable() }
        XCTAssertEqual(held.count, SceneRenderer.framesInFlight)
        relay.prefetch(layer)
        let started = CACurrentMediaTime()
        XCTAssertTrue(fetching(relay.take(layer, patience: DrawableRelay3D.patience)))
        XCTAssertLessThan(CACurrentMediaTime() - started, 0.05, "the main thread waits at most its patience, never for a free drawable")
        held.removeAll()
        var drawable: CAMetalDrawable?
        let deadline = Date().addingTimeInterval(3)
        while drawable == nil, Date() < deadline { drawable = ready(relay.take(layer, patience: 0.05)) }
        let got = try XCTUnwrap(drawable, "a drawable that comes free reaches the next frame")
        XCTAssertEqual(got.texture.width, 64)
        XCTAssertEqual(got.texture.height, 48)
    }

    private func fetched(_ relay: DrawableRelay3D) {
        let deadline = Date().addingTimeInterval(3)
        while !relay.holdsDrawable, Date() < deadline { Thread.sleep(forTimeInterval: 0.002) }
        XCTAssertTrue(relay.holdsDrawable)
    }

    func testStaleOrResetDrawablesAreNeverHandedOut() throws {
        guard let metal = Metal3D.shared() else { throw XCTSkip("Metal unavailable") }
        let layer = layer(metal)
        let relay = DrawableRelay3D()
        relay.prefetch(layer)
        fetched(relay)
        layer.drawableSize = CGSize(width: 80, height: 48)
        let resized = relay.take(layer, patience: 1)
        XCTAssertNil(ready(resized), "a drawable fetched before a resize is dropped")
        XCTAssertFalse(fetching(resized))
        relay.prefetch(layer)
        fetched(relay)
        layer.framebufferOnly = false
        XCTAssertNil(ready(relay.take(layer, patience: 1)), "a framebuffer-only drawable never reaches a pass that reads it")
        relay.prefetch(layer)
        relay.reset()
        XCTAssertNil(ready(relay.take(layer, patience: 1)), "a fetch issued before a reset is dropped")
        relay.prefetch(layer)
        XCTAssertNotNil(ready(relay.take(layer, patience: 1)))
    }

    func testATickingSceneSkipsAFrameInsteadOfBlockingAndKeepsItsClockUntilItDraws() throws {
        guard let frame = try Ascii3DTests.render("""
            Scene3D(camera: .perspective(fov: 40, position: [0, 3, 6], target: [0, 0, 0]), background: "#000") {
                Light(.directional, intensity: 1, direction: [0, -1, -0.5])
                Mesh(.box)
            }.frame(width: 200, height: 150)
            """, size: CGSize(width: 200, height: 150)), let renderer = frame.plugin.renderer else { throw XCTSkip("Metal unavailable") }
        let plugin = frame.plugin
        plugin.stopFrames = {}
        defer { plugin.stopFrames = nil }
        plugin.render(dt: 0)
        renderer.waitIdle()
        _ = renderer.drawables.take(renderer.layer, patience: 1)
        var held: [CAMetalDrawable] = []
        while held.count < SceneRenderer.framesInFlight, let drawable = renderer.layer.nextDrawable() { held.append(drawable) }
        renderer.drawables.prefetch(renderer.layer)
        let draws = plugin.stats.draws
        let started = CACurrentMediaTime()
        plugin.render(dt: 0)
        XCTAssertLessThan(CACurrentMediaTime() - started, 0.05, "no free drawable: the frame is skipped, the main thread does not wait")
        XCTAssertEqual(plugin.stats.draws, draws)
        XCTAssertTrue(renderer.drawablePending)
        XCTAssertTrue(plugin.wantsClock, "the clock keeps running until the skipped frame is drawn")
        XCTAssertEqual(plugin.skippedFrames & 1, 1, "skips are remembered so only a run of them reaches the frame pacer")
        held.removeAll()
        let deadline = Date().addingTimeInterval(3)
        while plugin.stats.draws == draws, Date() < deadline { plugin.render(dt: 0) }
        XCTAssertEqual(plugin.stats.draws, draws + 1)
        XCTAssertFalse(renderer.drawablePending)
        XCTAssertEqual(plugin.skippedFrames & 1, 0)
        renderer.waitIdle()
    }
}
