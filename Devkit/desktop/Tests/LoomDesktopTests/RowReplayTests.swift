@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class RowReplayTests: XCTestCase {
    private struct Film {
        let size: CGSize
        let scale: Float
        let frame: (Double) -> Void
        let step: (Int) -> Bool
    }

    private static var film: Film?

    private func picture(_ film: Film) throws -> Data {
        Self.film = film
        defer { Self.film = nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(loom_host_capture(file.path, Float(film.size.width), Float(film.size.height), film.scale, { _, _, scale, _ in RowReplayTests.film?.frame(Double(scale)) },
                                        { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { RowReplayTests.film?.step(Int($0)) ?? false }))
        return try Data(contentsOf: file)
    }

    private let source = """
    state rows = []
    state ink = "text"
    ScrollView {
        VStack(spacing: 6) {
            for row in rows key row.id {
                HStack(spacing: 8) {
                    Circle().fill("accent").frame(width: 28, height: 28)
                    VStack(alignment: "leading", spacing: 3) {
                        Text(row.title).font(size: 13, weight: "bold")
                        Text(row.body).font(size: 12).color("secondary")
                        Text("plain")
                        if row.id % 4 == 0 { Text("slanted").font(size: 11).transform(matrix: [1, 0.2, 0, 1, 4, 0]) }
                        if row.id % 4 == 2 { HStack(spacing: 4) { for n in [1, 2] key n { HStack { Rect().fill("accent").frame(width: 6 + n, height: 8) } } }.replicate(count: 3, x: 30, opacity: -0.2) }
                        if row.id % 4 == 3 { Text("round the edge").font(size: 10).frame(width: 90, height: 40).alongPath(radius: 12, speed: 20) }
                        if row.live > 0 { Text("live").font(size: 11).keyframes(opacity: [1, 0.2, 1], duration: 0.4, repeat: true, restart: row.live) }
                        ZStack { Rect().fill("red").frame(width: 60, height: 20) Text("cut off here") }.frame(width: 40, height: 14).cornerRadius(5).clip()
                    }
                    .padding(8).background("surface").cornerRadius(10).border("separator", width: 1)
                }
                .padding(4).hoverColor("highlight").animation(0.2)
            }
        }
    }
    .color(ink).fillWidth().fillHeight().id("feed")
    """

    private func rows(_ count: Int, edited: Int? = nil) -> Value {
        .list((0..<count).map { i in
            .record(["id": .int(i), "title": .string("Row \(i)"), "body": .string(i == edited ? "edited" : String(repeating: "word \(i) ", count: 1 + i % 5)), "live": .int(i % 4 == 1 ? (i == 25 && edited != nil ? 2 : 1) : 0)])
        })
    }

    private func feed(_ change: String = "", steps: Int, scale: Float, reuses: Bool) throws -> (picture: Data, replayed: Int) {
        let size = CGSize(width: 260, height: 300), source = source.replacingOccurrences(of: ".padding(4)", with: ".padding(4)" + change)
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: ["rows": rows(30)])
        var time = 0.0
        screen.painter.reusesRows = reuses
        screen.clock.uptime = { time }
        let picture = try picture(Film(size: size, scale: scale, frame: { screen.frame(size, scale: $0, time: time) }, step: { step in
            guard step < steps else { return false }
            time = Double(step + 1) / 60
            screen.scroll(CGPoint(x: 100, y: 100), dx: 0, dy: step % 9 == 8 ? 11.3 : step % 5 == 4 ? -3.7 : -6, precise: true)
            switch step {
            case 8: screen.change(0) { $0.set("rows", self.rows(30, edited: 2)) }
            case 14: screen.move(CGPoint(x: 120, y: 90), held: false)
            case 20: screen.change(0) { $0.set("ink", "accent") }
            case 26: screen.repaint(dark: true)
            case 32: screen.change(0.2) { $0.set("rows", self.rows(31, edited: 3)) }
            default: break
            }
            return true
        }))
        return (picture, screen.painter.replayed)
    }

    func testReplayedRowsLookLikePaintedOnes() throws {
        for scale in [Float(1), 2] {
            for steps in [3, 7, 9, 13, 15, 18, 21, 25, 27, 31, 33, 37, 48] {
                let painted = try feed(steps: steps, scale: scale, reuses: false), replayed = try feed(steps: steps, scale: scale, reuses: true)
                XCTAssertEqual(painted.replayed, 0)
                XCTAssertGreaterThan(replayed.replayed, 0)
                XCTAssertEqual(replayed.picture, painted.picture, "step \(steps) at \(scale)x")
            }
        }
    }

    func testARowWithAMatrixIsPaintedInEveryFrame() throws {
        for matrix in ["[1.1, 0, 0, 1.1, 8, 0]", "[1, 0.1, 0, 0.9, 0, 0]"] {
            let change = ".transform(matrix: \(matrix))"
            for steps in [9, 33] {
                let painted = try feed(change, steps: steps, scale: 1, reuses: false), shown = try feed(change, steps: steps, scale: 1, reuses: true)
                XCTAssertEqual(shown.replayed, 0)
                XCTAssertEqual(shown.picture, painted.picture, "\(matrix) step \(steps)")
            }
        }
    }

    private let list = """
    state rows = []
    state open = -1
    state marked = -1
    state gone = -1
    ScrollView {
        VStack(spacing: 4) {
            for row in rows key row {
                if row != gone {
                    HStack(spacing: 6) {
                        Rect().fill("accent").frame(width: open == row ? 90 : 20, height: 20).opacity(open == row ? 0.4 : 1)
                        if row == 3 { Circle().fill("red").frame(width: 8, height: 8).keyframes(opacity: [0.2, 1], duration: 0.05) }
                        Text("Row \\(row)").font(size: 13)
                        if marked == row { HStack { Rect().fill(open == row ? "accent" : "red").frame(width: 16, height: 16) }.transition("fade/0.2/linear|fade/0.2/linear") }
                    }
                    .padding(4).fillWidth().background(open == row ? "highlight" : "surface").transition("fade/0.2/linear|fade/0.2/linear")
                }
            }
        }
    }
    .fillWidth().fillHeight()
    """

    private func play(of source: String? = nil, _ steps: Int, scale: Float = 2, reuses: Bool, _ act: @escaping (Int, Screen) -> Void) throws -> (picture: Data, replays: [Int]) {
        let size = CGSize(width: 260, height: 300)
        let screen = try Screen(document: LoomCompiler.compile(source ?? list), title: "", size: size, state: ["rows": numbers(0..<40)])
        var time = 0.0, counts: [Int] = []
        screen.painter.reusesRows = reuses
        screen.clock.uptime = { time }
        let picture = try picture(Film(size: size, scale: scale, frame: { screen.frame(size, scale: $0, time: time) }, step: { step in
            counts.append(screen.painter.replayed)
            guard step < steps else { return false }
            time = Double(step + 1) / 60
            act(step, screen)
            return true
        }))
        return (picture, zip(counts.dropFirst(), counts).map { $0 - $1 })
    }

    private func numbers(_ values: some Sequence<Int>) -> Value { .list(values.map(Value.int)) }

    private func compare(of source: String? = nil, _ steps: some Sequence<Int>, scale: Float = 2, _ act: @escaping (Int, Screen) -> Void) throws {
        for count in steps {
            let painted = try play(of: source, count, scale: scale, reuses: false, act), replayed = try play(of: source, count, scale: scale, reuses: true, act)
            XCTAssertEqual(replayed.picture, painted.picture, "step \(count) at \(scale)x")
        }
    }

    func testRowsReplayWhileAnotherRowMoves() throws {
        func act(_ step: Int, _ screen: Screen) {
            if step == 3 { screen.change(0.3) { $0.set("open", .int(3)) } }
            if step == 10 { screen.change(0.3) { $0.set("open", .int(5)) } }
        }
        try compare([4, 5, 8, 11, 12, 17, 21, 22, 23, 28, 29, 30, 34], act)
        let replays = try play(40, reuses: true, act).replays
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(replays[6..<30].min()), 6)
        XCTAssertGreaterThan(try XCTUnwrap(replays.last), try XCTUnwrap(replays[6..<30].max()))
    }

    func testRowsThatLeaveTheWindowDuringAnAnimatedChange() throws {
        try compare([4, 5, 7, 9, 10, 12, 15, 16, 19, 24, 27, 33, 36]) { step, screen in
            if step == 3 { screen.change(0.3) { $0.set("rows", self.numbers(Array(1..<40) + [0])) } }
            if step == 8 { screen.change(0.3) { $0.set("rows", self.numbers([1, 2, 100, 3] + Array(5..<40) + [0])) } }
            if step == 14 { screen.change(0.3) { $0.set("rows", self.numbers([35, 1, 2, 100, 3] + Array(5..<35) + Array(36..<40) + [0])) } }
        }
    }

    func testRowsReplayWhileAnotherFades() throws {
        func act(_ step: Int, _ screen: Screen) {
            switch step {
            case 3: screen.change(0) { $0.set("marked", .int(2)) }
            case 8: screen.change(0) { $0.set("marked", .int(4)) }
            case 9: screen.change(0.3) { $0.set("open", .int(4)) }
            case 14: screen.change(0) { $0.set("gone", .int(1)) }
            case 22: screen.change(0) { $0.set("gone", .int(5)) }
            default: break
            }
        }
        try compare([4, 5, 9, 10, 12, 15, 16, 20, 23, 25, 27, 30, 36], act)
        let replays = try play(40, reuses: true, act).replays
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(replays[5..<14].min()), 5)
    }

    func testRowsThatEnterWithKeyframesKeepTheirClock() throws {
        let source = """
        state rows = []
        state open = false
        VStack(spacing: 2) {
            for row in rows key row {
                if open { ZStack { Rect().fill("red").frame(width: 12, height: 12) }.keyframes(opacity: [1, 0.2, 1], duration: 0.3, repeat: true).transition("grow/0.2/linear|") }
            }
        }
        """
        try compare(of: source, [3, 4, 5, 6, 9, 14, 20]) { step, screen in if step == 2 { screen.change(0) { $0.set("open", .bool(true)) } } }
    }

    func testRowsThatMoveToAnEdgeBetweenPixels() throws {
        let source = """
        state rows = []
        ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(spacing: 3) {
                    for row in rows key row { ZStack(alignment: .topLeading) { Rect().fill("red").frame(width: 60, height: 12).offset(y: 1) }.frame(width: 80, height: 16) }
                }
            }.fillWidth().frame(height: 110)
        }.padding(0.13).fillWidth().fillHeight()
        """
        func act(_ step: Int, _ screen: Screen) {
            if step == 3 || step == 8 { screen.scroll(CGPoint(x: 100, y: 60), dx: 0, dy: step == 3 ? -24 : 19, precise: true) }
        }
        try compare(of: source, [4, 7, 9, 10, 12], scale: 1, act)
        try compare(of: source, [4, 7, 9, 10, 12], act)
    }

    func testViewsInsideAClippedRowReplayWhileItMoves() throws {
        let source = """
        state rows = []
        ScrollView {
            VStack(spacing: 4) {
                for row in rows key row {
                    HStack(spacing: 6) {
                        Rect().fill("red").frame(width: 10, height: 10).keyframes(opacity: [0.2, 1], duration: 5)
                        ZStack { Rect().fill("accent").frame(width: 60, height: 30) }.frame(width: 40, height: 20)
                    }.padding(4).background("surface").clip()
                }
            }
        }.fillWidth().fillHeight()
        """
        func act(_ step: Int, _ screen: Screen) { screen.scroll(CGPoint(x: 100, y: 100), dx: 0, dy: -6, precise: true) }
        try compare(of: source, [3, 6, 9], act)
        let replays = try play(of: source, 9, reuses: true, act).replays
        XCTAssertGreaterThan(try XCTUnwrap(replays[4...].min()), 5)
    }

    func testRowsCutByTheEdgeReplayInTheirPlace() throws {
        let source = """
        state rows = []
        state tall = 205
        ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(spacing: 4) {
                    for row in rows key row {
                        HStack(spacing: 6) {
                            Rect().fill(row % 2 == 0 ? "accent" : "red").frame(width: 20, height: 40)
                            if row == 1 { Image("icon.unknown").frame(width: 16, height: 16) }
                            if row % 3 == 0 { ZStack { Rect().fill("green").frame(width: 64, height: 32) }.frame(width: 40, height: 40).cornerRadius(9).clip() }
                            if row == 2 { Circle().fill("green").frame(width: 16, height: 16).offset(x: 100, y: 100) }
                            VStack(alignment: "leading", spacing: 2) { for line in [1, 2, 3] key line { Text("Line \\(line)").font(size: 10) } }
                        }.padding(4).background("surface").cornerRadius(7).shadow(color: "text", radius: 6, opacity: 0.5)
                    }
                }
            }.fillWidth().frame(height: tall)
        }.fillWidth().fillHeight()
        """
        func act(_ step: Int, _ screen: Screen) {
            switch step {
            case 4, 5: screen.scroll(CGPoint(x: 100, y: 100), dx: 0, dy: -7, precise: true)
            case 9: screen.change(0) { $0.set("tall", .double(231)) }
            case 13: screen.change(0) { $0.set("tall", .double(190)) }
            case 17: screen.scroll(CGPoint(x: 100, y: 100), dx: 0, dy: -80.4, precise: true)
            default: break
            }
        }
        for scale in [Float(1), 1.25, 1.5, 2] { try compare(of: source, [3, 5, 6, 7, 10, 11, 14, 15] + (scale == scale.rounded() ? [18, 19, 22] : []), scale: scale, act) }
        let replays = try play(of: source, 22, reuses: true, act).replays
        XCTAssertEqual(replays[2], 6)
        XCTAssertLessThan(replays[5], 6)
        XCTAssertEqual(replays[9], 0)
        XCTAssertEqual(replays[12], 6)
        XCTAssertEqual(replays[21], 7)
    }
}
