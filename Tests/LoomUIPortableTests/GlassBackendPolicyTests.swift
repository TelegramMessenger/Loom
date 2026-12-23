@testable import LoomUI
import XCTest

final class GlassBackendPolicyTests: XCTestCase {
    func testRequestResolutionAndAbsolutePath() {
        let invalid = LoomGlassBackendPolicy(environment: ["TG_LOOM_GLASS_BACKEND": "other", "LOOM_GPUI_BUNDLE": "./a"])
        XCTAssertFalse(invalid.isRequestedByEnvironment)
        XCTAssertEqual(invalid.requested, .metal)
        XCTAssertNil(invalid.bundlePath)
        var policy = LoomGlassBackendPolicy(environment: ["TG_LOOM_GLASS_BACKEND": "gpui", "LOOM_GPUI_BUNDLE": "/a"])
        XCTAssertTrue(policy.isRequestedByEnvironment)
        XCTAssertEqual(policy.bundlePath, "/a")
        XCTAssertEqual(policy.active(hasGPUI: false), .metal)
        XCTAssertEqual(policy.active(hasGPUI: true), .gpui)
        XCTAssertFalse(policy.select(.gpui))
        XCTAssertTrue(policy.select(.metal))
        XCTAssertEqual(policy.active(hasGPUI: true), .metal)
    }

    func testReportsOnceButCountsEveryMiss() {
        var stats = LoomGlassDrawStats()
        stats.drew()
        XCTAssertTrue(stats.missed("texture"))
        XCTAssertFalse(stats.missed("texture"))
        XCTAssertTrue(stats.missed("buffer"))
        XCTAssertEqual(stats.draws, 1)
        XCTAssertEqual(stats.misses, 3)
    }
}

extension GlassBackendPolicyTests {
    private final class Renderer {}

    func testMissingRendererIsRememberedUntilInvalidation() {
        let cache = LoomGlassRendererCache<Renderer>()
        var attempts = 0
        var available: Renderer?
        func load() -> Renderer? {
            cache.resolve(for: .gpui, find: {
                attempts += 1
                return available
            }, warm: { XCTAssertTrue($0 === available) })
        }

        XCTAssertNil(load())
        available = Renderer()
        XCTAssertNil(load())
        XCTAssertEqual(attempts, 1)
        cache.invalidate()
        XCTAssertTrue(load() === available)
        XCTAssertEqual(attempts, 2)
    }

    func testRendererIsPublishedBeforeWarmUpAndReleasedWhenInvalidated() {
        let cache = LoomGlassRendererCache<Renderer>()
        var warmUps = 0
        func cached(_ backend: LoomGlassBackend) -> Renderer? {
            cache.resolve(for: backend, find: {
                XCTFail("unexpected lookup")
                return nil
            }, warm: { _ in XCTFail("unexpected warm-up") })
        }

        XCTAssertNil(cached(.metal))
        weak var observed: Renderer?
        do {
            let renderer = cache.resolve(for: .gpui, find: Renderer.init, warm: { made in
                warmUps += 1
                XCTAssertTrue(cached(.gpui) === made)
            })
            observed = renderer
            XCTAssertTrue(cached(.gpui) === renderer)
            XCTAssertNil(cached(.metal))
        }
        XCTAssertEqual(warmUps, 1)
        XCTAssertNotNil(observed)
        cache.invalidate()
        XCTAssertNil(observed)
    }
}
