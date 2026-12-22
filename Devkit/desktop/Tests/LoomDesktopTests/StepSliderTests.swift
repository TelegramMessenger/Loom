@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class StepSliderTests: XCTestCase {
    private let size = CGSize(width: 400, height: 70)
    private var picked: [String] = []

    private func open(_ steps: String, value: Double = 0, modifier: String = ".padding(h: 14, v: 12)", rightToLeft: Bool = false) throws -> Screen {
        let document = try LoomCompiler.compile("""
        state step = 0
        StepSlider(value: step, steps: \(steps))\(modifier).fillWidth().onChange { step = newValue; emit("pick", newValue) }
        """)
        let screen = try Screen(document: document, title: "", size: size, state: ["step": .double(value)], rightToLeft: rightToLeft)
        screen.emitted = { [unowned self] in picked.append($1.map(\.text).joined()); return true }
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

    private func track(_ count: Int, titled: Bool = true, markers: [CGFloat] = [], width: CGFloat = 400, scale: CGFloat = 2) -> StepTrack {
        StepTrack(size: CGSize(width: width, height: titled ? 70 : 40), inset: Insets(top: 12, leading: 14, bottom: 12, trailing: 14), count: count, titled: titled, markers: markers, scale: scale)
    }

    func testTitlesSitAboveTheirSteps() {
        let track = track(4), text = CGSize(width: 30, height: 16)
        XCTAssertEqual(track.line, CGRect(x: 14, y: 46, width: 372, height: 2))
        XCTAssertEqual((0..<4).map(track.mark), [14, 133, 257, 381].map { CGRect(x: $0, y: 42, width: 10, height: 10) })
        XCTAssertEqual((0..<4).map { track.title($0, text) }, [14, 122, 246, 356].map { CGRect(x: $0, y: 11, width: 30, height: 16) })
        XCTAssertEqual(track.knob(1), CGRect(x: 122, y: 37, width: 32, height: 20))
        XCTAssertEqual(track.pressArea, CGRect(x: -6, y: 31, width: 412, height: 32))
    }

    func testASingleTitleIsCentered() {
        XCTAssertEqual(track(1).title(0, CGSize(width: 31, height: 16)), CGRect(x: 185, y: 12, width: 31, height: 16))
    }

    func testMarkersInsetTheLine() {
        let track = track(3, titled: false, markers: [8, 11])
        XCTAssertEqual(track.line, CGRect(x: 42, y: 19, width: 313, height: 2))
        XCTAssertEqual(track.spacing, 156.5)
        XCTAssertEqual(track.marker(trailing: false, CGSize(width: 8, height: 14)), CGRect(x: 14, y: 13, width: 8, height: 14))
        XCTAssertEqual(track.marker(trailing: true, CGSize(width: 11, height: 18)), CGRect(x: 375, y: 11, width: 11, height: 18))
    }

    func testStepsStayOnPixels() {
        XCTAssertEqual([1, 2, 0, .nan].map { track(12, scale: $0).spacing }, [33, 33.5, 33, 33])
    }

    func testCrowdedStepsKeepTheTrackWithoutMarks() {
        let crowded = track(100_000)
        XCTAssertTrue(crowded.marks.isEmpty)
        XCTAssertEqual(crowded.step(at: 386), 99_999)
        XCTAssertEqual(track(5, width: 20).line.width, 0)
        XCTAssertTrue(track(5, width: 20).marks.isEmpty)
        XCTAssertEqual(track(5, width: 20).step(at: 400), 0)
        XCTAssertFalse(track(0).pressArea.contains(CGPoint(x: 14, y: 47)))
        XCTAssertEqual(track(4).step(at: .nan), 0)
        XCTAssertEqual(track(4).step(at: .infinity), 3)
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

    func testADragFollowsTheSteps() throws {
        let screen = try open(#"["1h", "1d", "1w", "Never"]"#)
        screen.down(CGPoint(x: 14, y: 47), button: 0, clicks: 1, modifiers: 0)
        for x in [75, 77, 199, 201, 500] {
            screen.move(CGPoint(x: x, y: 10), held: true)
            screen.frame(size, scale: 1, time: 0)
        }
        screen.up(CGPoint(x: 500, y: 10), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(picked, ["1", "2", "3"])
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
