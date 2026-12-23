@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class StoryRingPaintTests: XCTestCase {
    private func ring(_ fields: [String: Value], theme: String = "Day") throws -> StoryRingPaint {
        StoryRingPaint(.record(fields), palette: try Palette(file: nil, name: theme))
    }

    func testLiveRingHasOneOutlineAndUsesItsOwnGradient() throws {
        let paint = try ring(["count": .int(3), "unseen": .int(1), "live": .bool(true), "close": .bool(true),
                              "liveColors": .list([.string("#ff0000"), .string("#0000ff")])])
        XCTAssertNil(paint.model.arcs(diameter: 64))
        XCTAssertEqual(paint.model.activeColors, [Ink(rgb: 0xff0000), Ink(rgb: 0x0000ff)])
        XCTAssertEqual(paint.model.ringWidth, 2)
    }

    func testSeenColorsAndGradientDefaultsFollowTheTheme() throws {
        XCTAssertEqual(try ring([:]).model.seen, Array(repeating: Ink(rgb: 0xd8d8e1), count: 2))
        XCTAssertEqual(try ring([:], theme: "Night").model.seen, Array(repeating: Ink(rgb: 0x8e8e93, 0.5), count: 2))
        let custom = try ring(["seen": .string("#ab1234"), "count": .int(1)], theme: "Night")
        XCTAssertEqual(custom.model.seen, Array(repeating: Ink(rgb: 0xab1234), count: 2))
    }

    func testLoadingAndUploadSelectTheRightTrackAndColors() throws {
        let loading = try ring(["loading": .bool(true), "active": .bool(true), "close": .bool(true), "colors": .string("#ff0000")])
        XCTAssertEqual(loading.progressColors, [Ink(rgb: 0x7cd636), Ink(rgb: 0x26b470)])
        let upload = try ring(["upload": .double(0.1), "loading": .bool(true), "colors": .string("#ff0000")])
        XCTAssertEqual(upload.progressColors, Array(repeating: Ink(rgb: 0xff0000), count: 2))
        XCTAssertTrue(upload.model.showsProgress)
        XCTAssertFalse(try ring(["count": .int(1)]).model.showsProgress)
    }

    func testProgressStartsWhenShownAndStopsAfterFadingOut() throws {
        let source = """
        state busy = false
        ZStack { StoryRing(count: 2, unseen: 1, loading: busy).frame(width: 64, height: 64) }
        """
        let size = CGSize(width: 80, height: 80)
        let screen = try Screen(document: try LoomCompiler.compile(source), title: "", size: size, state: [:])
        func draw(_ time: Double) -> Double? {
            screen.frame(size, scale: 1, time: time)
            return screen.painter.wake
        }
        XCTAssertNil(draw(3))
        screen.runtime.set("busy", .bool(true))
        XCTAssertEqual(try XCTUnwrap(draw(5)), 1.0 / 60, accuracy: 1e-9)
        XCTAssertNotNil(draw(6))
        screen.runtime.set("busy", .bool(false))
        XCTAssertNotNil(draw(7))
        XCTAssertNotNil(draw(7.1))
        XCTAssertNil(draw(7.21))
        XCTAssertNil(draw(8))
    }

    func testUploadRetargetsFromTheDisplayedValueAndReducesMotionStopsTicks() throws {
        let doc = try LoomCompiler.compile("""
        state fraction = 0.25
        ZStack { StoryRing(count: 1, upload: fraction).frame(width: 64, height: 64) }
        """)
        let size = CGSize(width: 80, height: 80)
        let images = try Images(icons: nil, media: nil)
        let type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
        let session = LoomLayoutSession(document: doc, measurer: type, trust: .app, visibleRowsOnly: true)
        let painter = Painter(type: type, images: images, document: doc)
        func paint(_ time: Double) throws -> Float {
            let root = session.layout(in: size)
            painter.time = time
            _ = painter.paint(root, size: size, background: .clear)
            var upload: Float?
            root.forEachDescendant { if let ring = StoryRingState.of($0) { upload = ring.overlay?.model.upload } }
            return try XCTUnwrap(upload)
        }
        XCTAssertEqual(try paint(4), 0.25)
        session.runtime.set("fraction", .double(0.75))
        XCTAssertEqual(try paint(6), 0.25)
        XCTAssertEqual(try paint(6.15), 0.5, accuracy: 0.001)
        session.runtime.set("fraction", .double(1))
        XCTAssertEqual(try paint(6.15), 0.5, accuracy: 0.001)
        XCTAssertEqual(try paint(6.30), 0.75, accuracy: 0.001)
        session.runtime.set("fraction", .null)
        _ = try paint(6.31)
        session.runtime.set("fraction", .double(0.125))
        XCTAssertEqual(try paint(6.41), 0.125)
        session.runtime.set("fraction", .null)
        _ = try paint(7)
        session.runtime.set("fraction", .double(0.625))
        XCTAssertEqual(try paint(9), 0.625)
        painter.reducesMotion = true
        session.runtime.set("fraction", .double(1))
        XCTAssertEqual(try paint(9.01), 1)
        XCTAssertNil(painter.wake)
    }
}
