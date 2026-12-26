import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class CountedView: NSTextView {
    var moves = 0
    override func viewWillMove(toSuperview newSuperview: NSView?) {
        moves += 1
        super.viewWillMove(toSuperview: newSuperview)
    }
}

private final class NamedControl: LoomNativeControl {
    let name: String
    let view: NSView
    init(_ name: String) {
        self.name = name
        view = CountedView(frame: .zero)
    }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class PresentedNativeOrderTests: XCTestCase {
    private final class Stage {
        let view: LoomView
        let host: LoomPresentationHost
        let window: NSWindow
        var made: [String: NamedControl] = [:]
        var created = 0

        init(_ document: Document) throws {
            view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 300, height: 200), trust: .app, rendersInitially: false)
            host = LoomPresentationHost(frame: view.bounds)
            window = makeWindow(view, deferred: true)
            view.media = { [unowned self] e, _ in
                created += 1
                let control = NamedControl(e.style.image)
                made[e.style.image] = control
                return control
            }
            view.addSubview(host)
            view.updateNow()
            view.setPresentationHosts([(try XCTUnwrap(view.element(id: "container")), host)])
            view.updateNow()
        }

        var order: [String] { host.subviews.compactMap { v in made.values.first { $0.view === v }?.name } }

        func set(_ name: String, _ value: Value) {
            view.runtime.set(name, value)
            view.updateNow()
        }

        func moves(_ name: String) -> Int { (made[name]?.view as? CountedView)?.moves ?? -1 }
    }

    private let source = """
    state names = ["content", "header", "blur", "footer"]
    state late = true
    ZStack(alignment: .topLeading) {
        ZStack(alignment: .topLeading) {
            for n in names key n { Media(n).frame(width: 200, height: 120) }
            if late { Media("last").frame(width: 100, height: 20).id("last") }
        }.frame(width: 200, height: 120).id("container")
    }
    """

    func testEveryOpeningStacksNativesInDocumentOrder() throws {
        let document = try LoomCompiler.compile(source)
        for opening in 0 ..< 50 {
            let stage = try Stage(document)
            XCTAssertEqual(stage.order, ["content", "header", "blur", "footer", "last"], "opening \(opening)")
            stage.window.close()
        }
    }

    func testAddedRemovedAndMovedNativesKeepTheOrderWithoutBeingAddedAgain() throws {
        let stage = try Stage(try LoomCompiler.compile(source))
        defer { stage.window.close() }
        let content = try XCTUnwrap(stage.made["content"]?.view)
        XCTAssertTrue(stage.window.makeFirstResponder(content))
        let before = ["content", "header", "footer", "last"].map(stage.moves)
        stage.set("names", .list(["content", "header", "extra", "footer"].map(Value.string)))
        XCTAssertEqual(stage.order, ["content", "header", "extra", "footer", "last"])
        stage.set("names", .list(["content", "footer", "header", "extra"].map(Value.string)))
        XCTAssertEqual(stage.order, ["content", "footer", "header", "extra", "last"])
        stage.set("late", .bool(false))
        XCTAssertEqual(stage.order, ["content", "footer", "header", "extra"])
        stage.set("names", .list(["header", "content", "footer"].map(Value.string)))
        XCTAssertEqual(stage.order, ["header", "content", "footer"])
        XCTAssertEqual(["content", "header", "footer"].map(stage.moves), Array(before.prefix(3)), "views already in place are not added again")
        XCTAssertTrue(stage.window.firstResponder === content)
        XCTAssertEqual(stage.created, 6)
    }

    func testAForeignSubviewKeepsItsPlace() throws {
        let stage = try Stage(try LoomCompiler.compile(source))
        defer { stage.window.close() }
        let foreign = NSView()
        stage.host.addSubview(foreign, positioned: .below, relativeTo: nil)
        stage.set("names", .list(["footer", "content"].map(Value.string)))
        XCTAssertEqual(stage.order, ["footer", "content", "last"])
        XCTAssertTrue(stage.host.subviews.first === foreign)
    }
}
