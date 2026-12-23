@testable import LoomDesktop
import LoomCompiler
import XCTest

final class SegmentsTests: XCTestCase {
    private func picks(_ modifier: String = "", rightToLeft: Bool, at positions: [CGFloat]) throws -> [String] {
        let document = try LoomCompiler.compile("""
        Segments(titles: ["One", "Two", "Three"], selected: -1).fillWidth()\(modifier).onChange { emit("pick", newValue) }
        """)
        let size = CGSize(width: 306, height: 40)
        let screen = try Screen(document: document, title: "", size: size, state: [:], rightToLeft: rightToLeft)
        var picked = ""
        screen.emitted = { picked = $1.map(\.text).joined(); return true }
        screen.frame(size, scale: 1, time: 0)
        return positions.map { x in
            picked = "none"
            screen.down(CGPoint(x: x, y: 20), button: 0, clicks: 1, modifiers: 0)
            screen.up(CGPoint(x: x, y: 20), button: 0, clicks: 1, modifiers: 0)
            return picked
        }
    }

    func testMenuReportsTheSegmentUnderThePointerInBothDirections() throws {
        let document = try LoomCompiler.compile("""
        Segments(titles: ["All", "Missed", "Outgoing"], selected: 0).fillWidth().onMenu { emit("menu", segment) }
        """)
        let size = CGSize(width: 306, height: 40)
        for rtl in [false, true] {
            let screen = try Screen(document: document, title: "", size: size, state: [:], rightToLeft: rtl)
            var seen: [String] = []
            screen.emitted = { _, args in seen.append(args.first?.text ?? "missing"); return true }
            screen.frame(size, scale: 1, time: 0)
            for x in [1, 3, 103, 203, 303] {
                screen.down(CGPoint(x: x, y: 20), button: 1, clicks: 1, modifiers: 0)
            }
            XCTAssertEqual(seen, rtl ? ["-1", "2", "1", "0", "-1"] : ["-1", "0", "1", "2", "-1"])
        }
    }

    func testAValueOutsideTheTitlesSelectsNoSegment() throws {
        let document = try LoomCompiler.compile("""
        state tab = 0.0
        Segments(titles: ["One", "Two"], selected: tab).fillWidth()
        """)
        let size = CGSize(width: 306, height: 40)
        for (value, selected) in [(1, [false, true]), (-1, [false, false]), (2, [false, false]), (1e300, [false, false])] as [(Double, [Bool])] {
            let screen = try Screen(document: document, title: "", size: size, state: ["tab": .double(value)])
            screen.frame(size, scale: 1, time: 0)
            XCTAssertEqual(screen.accessNodes().map(\.on), selected, "\(value)")
        }
    }

    func testNonSegmentMenuPreservesCoordinatesAndReportsNoSegment() throws {
        let document = try LoomCompiler.compile("""
        Rect().frame(width: 40, height: 30).margin(leading: 20, top: 10).onMenu { emit("menu", x, y, rootX, rootY, segment) }
        """)
        let size = CGSize(width: 100, height: 60)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        var values: [String] = []
        screen.emitted = { _, args in values = args.map(\.text); return true }
        screen.frame(size, scale: 1, time: 0)
        screen.down(CGPoint(x: 25, y: 15), button: 1, clicks: 1, modifiers: 0)
        XCTAssertEqual(values, ["5", "5", "25", "15", "-1"])
    }

    func testLeftToRightSegmentsStartOnTheLeft() throws {
        XCTAssertEqual(try picks(rightToLeft: false, at: [1, 4, 102, 104, 202, 204, 302, 305]), ["0", "0", "0", "1", "1", "2", "2", "none"])
    }

    func testRightToLeftSegmentsStartOnTheRight() throws {
        XCTAssertEqual(try picks(rightToLeft: true, at: [305, 302, 204, 202, 104, 102, 4, 1]), ["0", "0", "0", "1", "1", "2", "2", "none"])
    }

    func testSegmentsKeptLeftToRightStartOnTheLeft() throws {
        XCTAssertEqual(try picks(".layoutDirection(.leftToRight)", rightToLeft: true, at: [1, 4, 102, 104, 202, 204, 302, 305]), ["0", "0", "0", "1", "1", "2", "2", "none"])
    }

    private func control(_ titles: String, _ options: String = "", width: CGFloat = 400, rightToLeft: Bool = false) throws -> (width: CGFloat, slots: [CGRect], icons: [(name: String, rect: CGRect)]) {
        let screen = try Screen(document: LoomCompiler.compile("state tab = 0\nZStack { Segments(titles: [\(titles)], selected: tab\(options)) }"), title: "", size: CGSize(width: width, height: 60), state: ["tab": .double(0)], rightToLeft: rightToLeft)
        var icons: [(name: String, rect: CGRect)] = []
        screen.draw { name, canvas, rect in
            icons.append((name, canvas.t.bounds(rect)))
            return true
        }
        screen.frame(CGSize(width: width, height: 60), scale: 1, time: 0)
        let nodes = screen.accessNodes().filter { $0.role == .radioButton }, element = try XCTUnwrap(nodes.first).element
        return (element.frame.width, nodes.map(\.frame), icons)
    }

    func testIconsFollowTheTitleAndWidenTheirSegment() throws {
        let plain = try control("[\"id\": \"mail\", \"title\": \"Mail\"], \"All\"", ", fit: true")
        let one = try control("[\"id\": \"mail\", \"title\": \"Mail\", \"icon\": \"star\"], \"All\"")
        let two = try control("[\"id\": \"mail\", \"title\": \"Mail\", \"icons\": [\"star\", \"\", \"lock\"]], \"All\"")
        XCTAssertTrue(plain.icons.isEmpty)
        XCTAssertEqual(one.width - plain.width, 20)
        XCTAssertEqual(two.width - plain.width, 39)
        XCTAssertEqual(two.slots[0].width - plain.slots[0].width, 39, accuracy: 1e-6)
        XCTAssertEqual(two.icons.map(\.name), ["star", "lock"])
        XCTAssertEqual(two.icons[0].rect.size, CGSize(width: 18, height: 18))
        XCTAssertEqual(two.icons[0].rect.midY, 30, accuracy: 1e-6)
        XCTAssertEqual(two.icons[1].rect.minX - two.icons[0].rect.maxX, 1, accuracy: 1e-6)
        XCTAssertEqual(two.slots[0].maxX - two.icons[1].rect.maxX, 16, accuracy: 1e-6)
        let title = plain.slots[0].width - 32
        XCTAssertEqual(two.icons[0].rect.minX - two.slots[0].minX, 16 + title + 2, accuracy: 1e-6)
    }

    func testIconsComeBeforeTheTitleFromRightToLeft() throws {
        let titles = "[\"id\": \"mail\", \"title\": \"Mail\", \"icons\": [\"star\", \"lock\"]], \"All\""
        let left = try control(titles), right = try control(titles, rightToLeft: true)
        XCTAssertEqual(left.icons.count, 2)
        for (a, b) in zip(left.icons, right.icons) {
            XCTAssertEqual(a.name, b.name)
            XCTAssertEqual(a.rect.minX, 400 - b.rect.maxX, accuracy: 1e-6)
        }
    }

    func testCrowdedIconsAreMirrored() throws {
        let crowded = try control("[\"id\": \"mail\", \"title\": \"Mail\", \"icons\": [\"a\", \"b\", \"c\", \"d\"]], \"All\"", width: 60)
        let crowdedRTL = try control("[\"id\": \"mail\", \"title\": \"Mail\", \"icons\": [\"a\", \"b\", \"c\", \"d\"]], \"All\"", width: 60, rightToLeft: true)
        XCTAssertEqual(crowded.width, 60)
        XCTAssertEqual(crowded.icons.count, 4)
        XCTAssertEqual(crowdedRTL.icons.count, 4)
        for (a, b) in zip(crowded.icons, crowdedRTL.icons) {
            XCTAssertEqual(a.rect.minX, 60 - b.rect.maxX, accuracy: 1e-6)
        }
    }
}
