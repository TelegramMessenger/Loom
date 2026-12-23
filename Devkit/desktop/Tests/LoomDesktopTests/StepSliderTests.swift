@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class StepSliderTests: XCTestCase {
    private let size = CGSize(width: 400, height: 70)
    private var picked: [String] = []

    private func make(_ steps: String, value: Double = 0, modifier: String = ".padding(h: 14, v: 12)", change: String = "step = newValue; ", meta: String = "", rightToLeft: Bool = false) throws -> Screen {
        let document = try LoomCompiler.compile("""
        \(meta)
        state step = 0
        StepSlider(value: step, steps: \(steps))\(modifier).fillWidth().onChange { \(change)emit("pick", newValue) }
        """)
        let screen = try Screen(document: document, title: "", size: size, state: ["step": .double(value)], rightToLeft: rightToLeft)
        screen.emitted = { [unowned self] in picked.append($1.map(\.text).joined()); return true }
        return screen
    }

    private func open(_ steps: String, value: Double = 0, modifier: String = ".padding(h: 14, v: 12)", change: String = "step = newValue; ", meta: String = "", rightToLeft: Bool = false) throws -> Screen {
        let screen = try make(steps, value: value, modifier: modifier, change: change, meta: meta, rightToLeft: rightToLeft)
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func press(_ screen: Screen, _ x: CGFloat, _ y: CGFloat = 47) -> String? {
        picked = []
        screen.down(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 0)
        return picked.last
    }

    private func drag(_ screen: Screen, _ points: [CGFloat]) {
        screen.down(CGPoint(x: points[0], y: 47), button: 0, clicks: 1, modifiers: 0)
        for x in points.dropFirst() {
            screen.move(CGPoint(x: x, y: 10), held: true)
            screen.frame(size, scale: 1, time: 0)
        }
    }

    private func release(_ screen: Screen, _ x: CGFloat) {
        screen.up(CGPoint(x: x, y: 10), button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 0)
    }

    private func shot(_ screen: Screen) throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["steps.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    private func titles(_ count: Int, _ shown: [Int: String]) -> String {
        "[" + (0..<count).map { "[\"title\": \"\(shown[$0] ?? "")\"]" }.joined(separator: ", ") + "]"
    }

    func testAPressPicksTheNearestDrawnStep() throws {
        let screen = try open(#"["1h", "1d", "1w", "Never"]"#)
        XCTAssertEqual([399, 77, 75, 262, 199, 201, 325].map { press(screen, $0) }, ["3", "1", "0", "2", "1", "2", "3"])
    }

    func testAPressAboveTheTrackDoesNothing() throws {
        let screen = try open(#"["1h", "1d", "1w", "Never"]"#)
        XCTAssertNil(press(screen, 262, 19))
        XCTAssertEqual(press(screen, 262, 32), "2")
    }

    func testADragReportsItsStepOnRelease() throws {
        let screen = try open(#"["1h", "1d", "1w", "Never"]"#)
        drag(screen, [14, 77, 201, 500])
        XCTAssertEqual(picked, [])
        release(screen, 500)
        XCTAssertEqual(picked, ["3"])
        drag(screen, [386, 201, 77, 386])
        release(screen, 386)
        XCTAssertEqual(picked, ["3"])
    }

    func testTheThumbFollowsThePointerAndSnapsOnRelease() throws {
        var time = 0.0
        GlassClock.override = { time }
        defer { GlassClock.override = nil }
        let steps = #"[["label": "1h"], ["label": "1d"], ["label": "1w"], ["label": "Never"]]"#
        let screen = try open(steps), first = try shot(screen), second = try shot(open(steps, value: 1))
        screen.down(CGPoint(x: 14, y: 30), button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: 90, y: 30), held: true)
        let held = try shot(screen)
        XCTAssertNotEqual(held, first)
        XCTAssertNotEqual(held, second)
        release(screen, 90)
        time = 10
        XCTAssertEqual(try shot(screen), second)
    }

    func testADisabledSliderDropsItsDrag() throws {
        let screen = try open(#"["1h", "1d", "1w", "Never"]"#, modifier: ".padding(h: 14, v: 12).disabled(locked)", meta: "state locked = false")
        drag(screen, [14, 201])
        screen.show(["locked": .bool(true)])
        screen.frame(size, scale: 1, time: 0)
        release(screen, 201)
        XCTAssertEqual(picked, [])
    }

    func testARefusedStepCanBePickedAgain() throws {
        let screen = try open(#"["1h", "1d", "1w", "Never"]"#, change: "")
        screen.clock.uptime = { 0 }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(press(screen, 386), "3")
        XCTAssertNil(press(screen, 386))
        XCTAssertEqual(press(screen, 14), "0")
        XCTAssertEqual(press(screen, 386), "3")
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(press(screen, 386), "3")
    }

    func testAValueSetDuringADragCountsAsTheOldStep() throws {
        let screen = try open(#"["1h", "1d", "1w", "Never"]"#)
        drag(screen, [14, 201])
        screen.show(["step": .int(1)])
        screen.frame(size, scale: 1, time: 0)
        screen.move(CGPoint(x: 14, y: 10), held: true)
        release(screen, 14)
        XCTAssertEqual(picked, ["0"])
    }

    func testScreenReadersHearTheStepUnderTheThumb() throws {
        let screen = try open(#"["1h", "1d", "1w", "Never"]"#, change: "")
        screen.clock.uptime = { 0 }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(press(screen, 386), "3")
        screen.frame(size, scale: 1, time: 0.5)
        let node = try XCTUnwrap(screen.accessNodes().first)
        XCTAssertEqual(node.value, "Never")
        screen.perform(node, .decrement, value: .nan, text: "")
        XCTAssertEqual(picked.last, "2")
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(screen.accessNodes().first?.value, "1h")
    }

    func testStepsTakenBeforeAFrameAddUp() throws {
        let screen = try open(#"["A", "B", "C"]"#), node = try XCTUnwrap(screen.accessNodes().first)
        for action in [Access.Action.increment, .increment, .increment, .decrement] { screen.perform(node, action, value: .nan, text: "") }
        XCTAssertEqual(picked, ["1", "2", "1"])
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(screen.accessNodes().first?.value, "B")
    }

    func testAValueOutsideTheStepsIsNotAChange() throws {
        for (steps, value, action) in [(#"["A", "B", "C"]"#, 1e300, .increment), (#"["A", "B", "C"]"#, -5, .decrement), ("[]", 5, .increment)] as [(String, Double, Access.Action)] {
            let screen = try open(steps, value: value)
            screen.perform(try XCTUnwrap(screen.accessNodes().first), action, value: .nan, text: "")
            XCTAssertEqual(picked, [])
        }
    }

    func testEveryPartIsDrawn() throws {
        let markers = #"["A", "B", "C"], markers: [11, 15]"#
        let pictures = try [
            make(titles(3, [:])), make(titles(3, [:]), value: 1), make(titles(4, [:])), make(#"["A", "B", "C"]"#), make(markers),
            make(markers, meta: #"meta tokens = ["text": "accent"]"#), make(markers, meta: #"meta tokens = ["card": "accent"]"#),
        ].map(shot)
        XCTAssertEqual(Set(pictures).count, pictures.count)
    }

    func testCrowdedStepsKeepTheirTitles() throws {
        let pictures = try [[:], [0: "First"], [100: "Last"], [0: "First", 50: "Middle", 100: "Last"]].map { try shot(make(titles(101, $0))) }
        XCTAssertEqual(Set(pictures).count, pictures.count)
    }

    func testRightToLeftStepsStartOnTheRight() throws {
        let screen = try open(#"["1h", "1d", "1w"]"#, modifier: ".padding(leading: 60, top: 12, bottom: 12, trailing: 20)", rightToLeft: true)
        XCTAssertEqual([20, 259, 261, 340, 101, 99].map { press(screen, $0) }, ["2", "1", "0", nil, "1", "2"])
    }

    func testScreenReadersHearTheStep() throws {
        let screen = try open(#"[["title": "1h", "label": "1 hour"], ["title": "1d"], ["label": "1 week"]]"#)
        func node() throws -> Access.Node { try XCTUnwrap(screen.accessNodes().first) }
        XCTAssertEqual(try node().label, "1 hour \u{2013} 1 week")
        XCTAssertEqual(try node().value, "1 hour")
        for spoken in ["1d", "1 week", "1 week"] {
            screen.perform(try node(), .increment, value: .nan, text: "")
            screen.frame(size, scale: 1, time: 0)
            XCTAssertEqual(try node().value, spoken)
        }
    }

    func testAStepSliderKeepsItsOwnLabelAndValue() throws {
        let screen = try open(#"["A", "B"]"#, modifier: ".accessibility(label: \"Size\", value: \"Small\")")
        let node = try XCTUnwrap(screen.accessNodes().first)
        XCTAssertEqual(node.label, "Size")
        XCTAssertEqual(node.value, "Small")
    }

    func testValuesOutsideTheStepsUseTheNearestOne() throws {
        for (value, spoken, next) in [(-1, "A", "B"), (1e300, "C", "C"), (-1e300, "A", "B"), (.infinity, "A", "B"), (.nan, "A", "B")] as [(Double, String, String)] {
            XCTAssertEqual(press(try open(#"["A", "B", "C"]"#, value: value), 200), "1")
            let screen = try open(#"["A", "B", "C"]"#, value: value)
            XCTAssertEqual(screen.accessNodes().first?.value, spoken)
            screen.perform(try XCTUnwrap(screen.accessNodes().first), .increment, value: .nan, text: "")
            screen.frame(size, scale: 1, time: 0)
            XCTAssertEqual(screen.accessNodes().first?.value, next)
        }
    }
}
