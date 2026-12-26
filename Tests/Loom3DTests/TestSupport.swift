import AppKit
@testable import Loom3D
import LoomCompiler
@testable import LoomCore
import LoomUI
import XCTest

class Loom3DTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        Loom3D.install()
    }

    func view(_ source: String, trust: LoomTrust = .app, size: CGSize = CGSize(width: 400, height: 300)) throws -> LoomView {
        let v = try loomView(source, width: size.width, height: size.height, trust: trust)
        v.startSources()
        v.updateNow()
        return v
    }
}

class Headless3DTestCase: Loom3DTestCase {
    override func setUp() {
        super.setUp()
        Loom3D.headless = true
    }

    override func tearDown() {
        Loom3D.headless = false
        super.tearDown()
    }
}

func loomView(_ source: String, width: CGFloat, height: CGFloat, trust: LoomTrust = .app) throws -> LoomView {
    LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: width, height: height), trust: trust)
}

func bothPictures(_ source: String, _ asset: Model3DAsset, side: CGFloat = 160) throws -> (metal: [UInt8], portable: [UInt8]) {
    let view = try loomView(source, width: side, height: side)
    view.updateNow()
    let plugin = try XCTUnwrap(view.plugin(LoomScenePlugin.self))
    guard let still = plugin.still() else { throw XCTSkip("Metal is unavailable") }
    defer { still.removeFromSuperlayer() }
    let contents = try XCTUnwrap(still.contents) as! CGImage
    var metal = [UInt8](try XCTUnwrap(contents.dataProvider?.data) as Data)
    for i in stride(from: 0, to: metal.count, by: 4) { metal.swapAt(i, i + 2) }
    let runtime = LoomRuntime(document: try LoomCompiler.compile(source), trust: .app), driver = SceneDriver3D(trust: .app)
    driver.scene.modelResolver = { _, _ in asset }
    _ = runtime.flush()
    var found = runtime.root.kind == .scene3D ? runtime.root : nil
    runtime.root.forEachDescendant { if $0.kind == .scene3D { found = $0 } }
    let container = try XCTUnwrap(found)
    container.frame = CGRect(x: 0, y: 0, width: side, height: side)
    driver.sync(container)
    XCTAssertTrue(driver.draw(width: contents.width, height: contents.height))
    XCTAssertEqual(metal.count, driver.pixels.count)
    return (metal, driver.pixels)
}
