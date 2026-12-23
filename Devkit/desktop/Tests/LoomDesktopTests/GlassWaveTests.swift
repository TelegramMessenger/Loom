@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class GlassWaveTests: XCTestCase {
    private struct Stage {
        private let session: LoomLayoutSession
        private let painter: Painter

        init(_ source: String) throws {
            let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: type)
            painter = Painter(type: type, images: images, document: session.runtime.document)
        }

        func set(_ slot: String, _ value: Value) { session.runtime.set(slot, value) }

        func nextFrame(at time: Double) -> Double? {
            let size = CGSize(width: 400, height: 200)
            painter.time = time
            return painter.paint(session.layout(in: size), size: size, background: .clear)
        }
    }

    private func spec(_ fields: [String: Value]) -> LoomGlassWaveSpec { LoomGlassWaveSpec(.record(fields)) }

    func testABarMovesOnlyInAnActiveWindow() {
        let ends = [Ink(0, 0, 0), Ink(1, 1, 1)], bar = GlassWave(spec(["seed": .int(7)]))
        bar.update(1, ends, active: false, still: false, at: 0)
        XCTAssertFalse(bar.isMoving)
        bar.update(1, ends, active: true, still: false, at: 1)
        XCTAssertTrue(bar.isMoving)
        bar.update(1, ends, active: true, still: false, at: 9)
        XCTAssertTrue(bar.isMoving)
        bar.update(1, ends, active: false, still: false, at: 10)
        XCTAssertFalse(bar.isMoving)
    }

    func testAFlatOrStillBarRests() {
        for fields in [["flat": Value.bool(true)], ["animated": Value.bool(false)]] {
            let bar = GlassWave(spec(fields))
            bar.update(1, [Ink(0, 0, 0), Ink(1, 1, 1)], active: true, still: false, at: 0)
            XCTAssertFalse(bar.isMoving)
        }
    }

    func testReducedMotionStopsTheWaveAndTheColorFade() {
        let black = Ink(0, 0, 0), white = Ink(1, 1, 1)
        for fields in [["seed": Value.int(7)], ["seed": Value.int(7), "disc": Value.int(40)]] {
            let wave = GlassWave(spec(fields))
            wave.update(1, [black, black], active: true, still: false, at: 0)
            XCTAssertTrue(wave.isMoving)
            wave.update(1, [white, white], active: true, still: true, at: 1)
            XCTAssertFalse(wave.isMoving)
            XCTAssertEqual(wave.colors(at: 1), [white, white])
        }
    }

    func testADiscRestsAfterItsRingsAreBack() throws {
        let stage = try Stage("""
        state on = false
        GlassWave(level: 1, animated: on, disc: 40, seed: 7)
        """)
        XCTAssertNil(stage.nextFrame(at: 0))
        stage.set("on", .bool(true))
        for i in 0..<30 { XCTAssertNotNil(stage.nextFrame(at: Double(i) / 60)) }
        stage.set("on", .bool(false))
        XCTAssertNotNil(stage.nextFrame(at: 0.5))
        var next: Double? = 0
        for i in 31..<45 { next = stage.nextFrame(at: Double(i) / 60) }
        XCTAssertNil(next)
    }

    func testAWaveWithoutRoomAsksForNoFrames() throws {
        for width in [0, 40] {
            let stage = try Stage("ZStack { GlassWave(level: 1, disc: 40).frame(width: \(width), height: 40) }")
            for time in [0.0, 1] { XCTAssertEqual(stage.nextFrame(at: time) == nil, width == 0, "\(width)") }
        }
    }

    func testABarAFlatBarAndADiscAreDrawn() throws {
        func shot(_ source: String) throws -> Data {
            let screen = try Screen(document: LoomCompiler.compile("ZStack { \(source) }"), title: "", size: CGSize(width: 120, height: 120), state: [:])
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: file) }
            XCTAssertTrue(try Desktop.run(screen, Options(["wave.loom", "--shot", file.path])))
            return try Data(contentsOf: file)
        }
        let pictures = try ["", "GlassWave(seed: 7)", "GlassWave(flat: true, seed: 7)", "GlassWave(seed: 7, disc: 40)"].map {
            try shot($0.isEmpty ? "Spacer()" : $0 + ".frame(width: 100, height: 100)")
        }
        XCTAssertEqual(Set(pictures).count, pictures.count)
    }

    func testAColorChangeFadesAndThenRests() {
        let wave = GlassWave(spec(["animated": .bool(false), "seed": .int(7)])), black = Ink(0, 0, 0), white = Ink(1, 1, 1)
        wave.update(0, [black, black], active: true, still: false, at: 0)
        XCTAssertFalse(wave.isMoving)
        wave.update(0, [white, white], active: true, still: false, at: 1)
        XCTAssertTrue(wave.isMoving)
        XCTAssertEqual(wave.colors(at: 1)[0].r, 0, accuracy: 1e-9)
        XCTAssertEqual(wave.colors(at: 1.15)[0].r, 0.5, accuracy: 1e-9)
        wave.update(0, [white, white], active: true, still: false, at: 1.3)
        XCTAssertFalse(wave.isMoving)
        XCTAssertEqual(wave.colors(at: 1.3), [white, white])
    }

    func testCrestsJoinTheEndsOfTheBar() {
        let spec = spec(["seed": .int(7)])
        var model = LoomGlassWaveModel(crests: 3, seed: 7)
        model.setLevel(1)
        for _ in 0..<40 { model.advance(by: 1.0 / 60) }
        let values = model.parameters(width: 400, spec: spec)
        for shape in 0..<3 {
            let arcs = GlassWave.arcs(values, shape, corners: LoomGlassWaveModel.pointCount, handle: 0.5, closed: false) { CGPoint(x: $0.x * 400, y: spec.rest + $0.y * spec.amplitude) }
            XCTAssertEqual(arcs.count, 5)
            XCTAssertEqual(arcs[0].start.x, 17.5, accuracy: 0.001)
            XCTAssertEqual(arcs[0].start.y, 35, accuracy: 0.001)
            XCTAssertEqual(arcs[4].end.x, 382.5, accuracy: 0.001)
            XCTAssertEqual(arcs[4].end.y, 35, accuracy: 0.001)
            for (a, b) in zip(arcs, arcs.dropFirst()) { XCTAssertEqual(a.end, b.start) }
        }
    }
}
