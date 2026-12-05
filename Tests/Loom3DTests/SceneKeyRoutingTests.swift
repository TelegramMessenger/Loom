import XCTest
import AppKit
@testable import Loom3D
import LoomCompiler
import LoomCore
import LoomUI

final class SceneKeyRoutingTests: XCTestCase {
    override func setUp() {
        Loom3D.install()
        Loom3D.headless = true
    }

    override func tearDown() {
        Loom3D.headless = false
    }

    static let host = LoomLibrary(name: "host", summary: "Test host.", functions: [
        LoomFunction("pass", [], kind: .action, summary: "Leave the key to the app.")
    ])

    func view(_ source: String) throws -> LoomView {
        let libraries = LoomLibraries.standard.merged(with: LoomLibraries([SceneKeyRoutingTests.host]))
        libraries.implementAction("host.pass") { _, call in (call.origin as? LoomView)?.passEvent() }
        let doc = try LoomCompiler.compile(source, libraries: libraries)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let v = LoomView(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: 300, height: 300), trust: .user)
        v.updateNow()
        return v
    }

    func key(_ code: UInt16, _ characters: String, repeat isARepeat: Bool = false) -> LoomKeyEvent {
        LoomKeyEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: isARepeat, keyCode: code)!)
    }

    let source = """
    import host
    state shown = false
    state keys = []
    on key(name, down) {
        keys = keys + [name]
        if name == "escape" { host.pass() }
    }
    VStack {
        Text("terminal")
        if shown { Scene3D(camera: .ortho(size: 8)) { Mesh(.box) }.frame(height: 120) }
    }
    """

    func testKeysPassThroughWithoutASceneOnScreen() throws {
        let v = try view(source)
        let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
        XCTAssertFalse(p.keyDown(v, event: key(0, "a")), "no Scene3D on screen: the key goes on to the view and the app")
        XCTAssertEqual(v.runtime.value(of: "keys"), .list([]))
        v.runtime.set("shown", .bool(true))
        v.updateNow()
        XCTAssertTrue(p.keyDown(v, event: key(0, "a")))
        XCTAssertEqual(v.runtime.value(of: "keys"), .list([.string("a")]))
        XCTAssertTrue(p.keyDown(v, event: key(0, "a", repeat: true)), "a repeat of a taken key stays taken")
        XCTAssertFalse(p.keyDown(v, event: key(53, "\u{1b}")), "a handler that passes the key leaves it to the app")
        XCTAssertFalse(p.keyDown(v, event: key(53, "\u{1b}", repeat: true)))
        v.runtime.set("shown", .bool(false))
        v.updateNow()
        XCTAssertFalse(p.keyDown(v, event: key(1, "s")), "the scene left the screen")
    }
}
