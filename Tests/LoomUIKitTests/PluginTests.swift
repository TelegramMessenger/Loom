#if os(iOS)
import LoomPlatform
import Metal
import XCTest
@testable import Loom2D
@testable import Loom3D
@testable import LoomCore
@testable import LoomUI

final class PluginTests: XCTestCase {
    private static let physics = """
    import p2d
    state taps = []
    on tap(x, y) { taps = [x, y] }
    Physics {
        Rect().frame(width: 40, height: 40).offset(x: 130, y: 20).background("#ff0000").body(.dynamic).id("box")
    }.frame(width: 300, height: 400)
    """

    private static let scene = """
    import g3d
    state picked = ""
    on tap3d(id, x, y, z) { picked = id }
    VStack(spacing: 0) {
        Scene3D(camera: .perspective(position: [0, 8, 12], target: [0, 0, 0])) {
            Light(.ambient, intensity: 0.8)
            Mesh(.box).size(4).color("#e5484d").id("cube")
        }.frame(width: 300, height: 300).id("scene")
    }
    """

    override func setUp() {
        super.setUp()
        Loom2D.install()
        Loom3D.install()
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    private func assertShown(_ layer: CALayer, in view: UIView, file: StaticString = #filePath, line: UInt = #line) {
        var ancestor: CALayer? = layer
        while let current = ancestor, current !== view.layer { ancestor = current.superlayer }
        XCTAssertNotNil(ancestor, "not in the view's layer tree", file: file, line: line)
        XCTAssertFalse(layer.isHidden, file: file, line: line)
        XCTAssertFalse(layer.bounds.isEmpty, "\(layer.bounds)", file: file, line: line)
    }

    private func tap(_ host: LoomHost, at p: CGPoint) {
        host.view.touchPressBegan(host.event(.leftMouseDown, at: p))
        host.view.touchPressEnded(host.event(.leftMouseUp, at: p))
        host.view.updateNow()
    }

    func testMetalIsAvailableInTheSimulator() {
        XCTAssertNotNil(MTLCreateSystemDefaultDevice())
    }

    func testPhysicsBodiesFallOnTheFrameClock() throws {
        let host = try LoomHost(Self.physics, trust: .app)
        let plugin = try XCTUnwrap(host.view.plugin(LoomPhysicsPlugin.self))
        XCTAssertEqual(plugin.bodies.count, 1)
        let box = try XCTUnwrap(host.view.element(id: "box"))
        let layer = try XCTUnwrap(box.renderObject as? CALayer)
        let start = layer.transform.m42
        waitUntil { plugin.stats.frames >= 10 && layer.transform.m42 > start + 20 }
    }

    func testParticlesDrawIntoAMetalLayer() throws {
        let host = try LoomHost(Self.physics, trust: .app)
        let plugin = try XCTUnwrap(host.view.plugin(LoomPhysicsPlugin.self))
        plugin.perform("p2d.burst", [.double(150), .double(200), .double(80)])
        XCTAssertEqual(plugin.stats.particles, 80)
        XCTAssertTrue(plugin.stats.metalParticles)
        let layer = try XCTUnwrap(plugin.particleRenderer?.layer as? CAMetalLayer)
        waitUntil { layer.drawableSize.width > 0 && layer.drawableSize.height > 0 }
        assertShown(layer, in: host.view)
        XCTAssertEqual(layer.contentsScale, host.window.screen.scale)
    }

    func testATapOnThePhysicsViewReachesThePlugin() throws {
        let host = try LoomHost(Self.physics, trust: .app)
        tap(host, at: CGPoint(x: 40, y: 300))
        XCTAssertEqual(host.view.runtime.value(of: "taps"), .list([.double(40), .double(300)]))
    }

    func testASceneRendersIntoAMetalLayer() throws {
        let host = try LoomHost(Self.scene, trust: .app)
        let plugin = try XCTUnwrap(host.view.plugin(LoomScenePlugin.self))
        XCTAssertTrue(plugin.stats.metal)
        let layer = try XCTUnwrap(plugin.renderer?.layer)
        waitUntil { layer.drawableSize.width > 0 && plugin.stats.draws > 0 }
        assertShown(layer, in: host.view)
        let scale = host.window.screen.scale
        XCTAssertEqual(layer.bounds.size, CGSize(width: 300, height: 300))
        XCTAssertEqual(layer.drawableSize, CGSize(width: 300 * scale, height: 300 * scale))
    }

    func testATapOnTheSceneReachesThePlugin() throws {
        let host = try LoomHost(Self.scene, trust: .app)
        let scene = try host.frame(of: "scene")
        tap(host, at: CGPoint(x: scene.midX, y: scene.midY))
        XCTAssertEqual(host.view.runtime.value(of: "picked"), .string("cube"))
        tap(host, at: CGPoint(x: scene.minX + 5, y: scene.maxY - 5))
        XCTAssertEqual(host.view.runtime.value(of: "picked"), .string(""))
    }
}
#endif
