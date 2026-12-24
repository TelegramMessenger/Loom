@testable import LoomDesktop
import LoomCore
import XCTest

final class PopoverAnchorTrackingTests: XCTestCase {
    func testTrackingAndDismissalInDay() throws {
        try checkTracking(dark: false)
    }

    func testTrackingAndDismissalInNight() throws {
        try checkTracking(dark: true)
    }

    private func checkTracking(dark: Bool) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            (Desktop.layers, Desktop.screen, Desktop.back) = ([], nil, nil)
            try? FileManager.default.removeItem(at: folder)
        }

        let pageFile = folder.appendingPathComponent("page.loom")
        try """
        import scroll
        on shift(points) { scroll.toOffset("strip", points, false) }
        ZStack(alignment: .topLeading) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    Rect().fill(.accent).frame(width: 40, height: 40)
                        .onTap { emit("open", "popover") }.id("anchor")
                    Rect().frame(width: 200, height: 40)
                }
            }.frame(width: 100, height: 100).margin(leading: 96, top: 80).id("strip")
        }.fillWidth().fillHeight()
        """.write(to: pageFile, atomically: true, encoding: .utf8)
        let theme = dark ? "dark" : "light"
        try #"{"theme":"\#(theme)"}"#.write(to: folder.appendingPathComponent("page.mock.json"), atomically: true, encoding: .utf8)
        try """
        meta presentation = "popover"
        meta width = 60
        meta height = 50
        meta autoclose = false
        Rect().fillWidth().fillHeight()
        """.write(to: folder.appendingPathComponent("popover.loom"), atomically: true, encoding: .utf8)

        let page = try Screen(Options([pageFile.path]))
        Desktop.screen = try Desktop.start(with: page)
        var time = 0.0
        func draw() {
            frame(320, 240, 1, time)
            time += 1.0 / 60
        }
        func shift(to points: Double) {
            XCTAssertTrue(page.send("shift", [.double(points)]))
            draw()
            draw()
        }

        draw()
        let point = try page.tapPoint("anchor")
        XCTAssertEqual(point, CGPoint(x: 116, y: 100))
        for kind: UInt32 in 0...2 { mouse(kind, Float(point.x), Float(point.y), 0, 1, 0) }
        draw()
        let initialFrame = try XCTUnwrap(Desktop.card).frame
        weak var popover = Desktop.layers.last?.document
        XCTAssertEqual(Desktop.layers.count, 2)
        XCTAssertEqual(popover?.type.palette.isDark, dark)
        XCTAssertEqual(initialFrame.size, CGSize(width: 60, height: 50))
        XCTAssertEqual(initialFrame.midX, point.x)
        XCTAssertEqual(initialFrame.minY, point.y + 24)

        shift(to: 20)
        XCTAssertEqual(try page.tapPoint("anchor").x, point.x - 10)
        XCTAssertTrue(Desktop.layers.last?.document === popover)
        XCTAssertEqual(Desktop.card?.frame, initialFrame.offsetBy(dx: -10, dy: 0))

        var menuDismissals: [Value?] = []
        XCTAssertTrue(try XCTUnwrap(popover).showMenu([.record(["title": .string("Action")])]) {
            menuDismissals.append($0)
        })
        XCTAssertTrue(menuDismissals.isEmpty)

        shift(to: 52)
        XCTAssertTrue(page.hasElement("anchor"))
        XCTAssertThrowsError(try page.tapPoint("anchor"))
        XCTAssertNil(Desktop.card)
        XCTAssertNil(popover)
        XCTAssertTrue(Desktop.screen === page)
        XCTAssertEqual(menuDismissals, [nil])

        shift(to: 0)
        XCTAssertEqual(try page.tapPoint("anchor"), point)
        XCTAssertNil(Desktop.card)
        XCTAssertEqual(Desktop.layers.count, 1)
        XCTAssertEqual(menuDismissals, [nil])
    }
}
