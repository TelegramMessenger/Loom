import XCTest
import AppKit
import simd
@testable import Loom3D
@testable import Loom2D
@testable import LoomUI
import LoomCompiler
import LoomCore

final class PanelPlacementTests: XCTestCase {
    override func setUp() {
        Loom3D.install()
        Loom2D.install()
    }

    func pluginView(_ source: String, size: CGSize = CGSize(width: 600, height: 400)) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let v = LoomView(document: doc, frame: NSRect(origin: .zero, size: size), trust: .user, startsSources: false, rendersInitially: false)
        v.effectBudget = .pluginGame
        v.routesKeys = true
        v.routesShortcutKeys = true
        v.shapesOffMain = false
        v.startSources()
        v.updateNow()
        return v
    }

    static let farm = """
    import p2d
    state mode = "terminal"
    state signs = ["a"]
    VStack {
        if mode == "farm" {
            Scene3D(camera: .perspective(fov: 40, position: [0, 4, 9], target: [0, 0, 0]), background: "#00000000", shadows: false) {
                Light(.ambient, intensity: 0.6)
                Mesh(.plane).size([12, 1, 12]).color("#4a7a3a")
                for s in signs key s {
                    Group {
                        Panel3D(.layers, width: 2, depth: .front) {
                            Text("plot " + s).font(size: 14).monospaced().frame(width: 120, height: 30)
                        }.frame(width: 120, height: 30)
                    }.position([signs[0] == s ? -2 : 2, 1, 0]).rotation([0, 20, 0]).id("sign-" + s)
                }
            }.frame(width: 600, height: 300)
        }
        Physics(gravity: [0, 600]) { Rectangle().frame(width: 10, height: 10).body(.dynamic).id("piece") }.frame(width: 600, height: 100)
    }
    """

    func placed(_ v: LoomView, _ id: String) throws -> CATransform3D {
        let sign = try XCTUnwrap(v.element(withId: id))
        let panel = try XCTUnwrap(sign.children.first)
        return try XCTUnwrap(panel.renderObject as? CALayer).transform
    }

    func testPanelsInAPluginPageArePlacedInTheScene() throws {
        let v = try pluginView(PanelPlacementTests.farm)
        v.runtime.set("mode", .string("farm"))
        v.updateNow()
        let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
        p.render(dt: 0)
        XCTAssertNotEqual(try placed(v, "sign-a").m14, 0, "a panel gets the scene's perspective transform")
    }

    func testPanelsAddedWhileTheSceneIsPausedForSlowFramesAreStillPlaced() throws {
        let v = try pluginView(PanelPlacementTests.farm)
        v.runtime.set("mode", .string("farm"))
        v.updateNow()
        let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
        p.render(dt: 0)
        p.slowFrames = LoomScenePlugin.slowFramesToPause
        p.config.paused = true
        v.runtime.set("signs", .list([.string("a"), .string("b")]))
        v.updateNow()
        XCTAssertNotEqual(try placed(v, "sign-b").m14, 0, "a scene that paused its clock still places new panels instead of leaving them flat at its origin")
        XCTAssertEqual(p.placements.count, 2)
    }
}
