import XCTest
import AppKit
@testable import Loom2D
import LoomCompiler
import LoomCore
import LoomUI

final class PhysicsKeyRoutingTests: XCTestCase {
    override func setUp() {
        Loom2D.install()
    }

    static let host = LoomLibrary(name: "host", summary: "Test host.", functions: [
        LoomFunction("pass", [], kind: .action, summary: "Leave the key to the app.")
    ])

    func key(_ code: UInt16, _ characters: String) -> LoomKeyEvent {
        LoomKeyEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
    }

    func testKeysPassThroughWithoutAPhysicsContainerOnScreen() throws {
        let libraries = LoomLibraries.standard.merged(with: LoomLibraries([PhysicsKeyRoutingTests.host]))
        libraries.implementAction("host.pass") { _, call in (call.origin as? LoomView)?.passEvent() }
        let doc = try LoomCompiler.compile("""
        import host
        state falling = false
        state keys = []
        on key(name, modifiers) {
            keys = keys + [name]
            if name == "escape" { host.pass() }
        }
        VStack {
            Text("terminal")
            if falling { Physics { Text("a").body(.dynamic) }.frame(width: 200, height: 200) }
        }
        """, libraries: libraries)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let v = LoomView(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: 300, height: 300), trust: .user)
        v.updateNow()
        let p = try XCTUnwrap(v.plugin(LoomPhysicsPlugin.self))
        XCTAssertFalse(p.keyDown(v, event: key(0, "a")), "without a Physics container on screen the view routes the key with its modifiers")
        XCTAssertEqual(v.runtime.value(of: "keys"), .list([]))
        v.runtime.set("falling", .bool(true))
        v.updateNow()
        XCTAssertTrue(p.keyDown(v, event: key(0, "a")))
        XCTAssertEqual(v.runtime.value(of: "keys"), .list([.string("a")]))
        XCTAssertFalse(p.keyDown(v, event: key(53, "\u{1b}")), "a handler that passes the key leaves it to the app")
        v.runtime.set("falling", .bool(false))
        v.updateNow()
        XCTAssertFalse(p.keyDown(v, event: key(1, "s")))
    }
}
