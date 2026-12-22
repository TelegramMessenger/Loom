@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ShaderFillTests: XCTestCase {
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
            let size = CGSize(width: 200, height: 200)
            painter.time = time
            return painter.paint(session.layout(in: size), size: size, background: .clear)
        }

        func seconds(_ id: String) throws -> Double {
            let root = try XCTUnwrap(session.runtime.root)
            var found = root.style.id == id ? root : nil
            root.forEachDescendant { if $0.style.id == id { found = $0 } }
            return ShaderTime.of(try XCTUnwrap(found)).seconds
        }
    }

    private func blob(_ list: [Value]) throws -> ShaderBlob { ShaderBlob(ShaderArguments(list, try Palette(file: nil, name: "Day"))) }

    func testOnlyBuiltInMetalViewsAreFills() {
        func fill(_ fields: [String: Value]) -> ShaderFill? { ShaderFill(.record(LoomRecord(fields))) }
        XCTAssertEqual(fill(["value": .string("blob"), "fill": .bool(true)]), .blob)
        XCTAssertNil(fill(["value": .string("blob")]))
        XCTAssertNil(fill(["value": .string("glowPulse"), "fill": .bool(true)]))
        XCTAssertNil(fill(["value": .string("blob"), "fill": .bool(true), "instances": .list([])]))
        XCTAssertNil(ShaderFill(.null))
    }

    func testArgumentsArePackedLikeUniforms() throws {
        let palette = try Palette(file: nil, name: "Day"), accent = try XCTUnwrap(palette.colors["accent"])
        let packed = ShaderArguments([.double(0.5), .list([.int(1), .int(2)]), .string("accent"), .string("#FF000080"), .double(.nan), .double(1e300)], palette).values
        XCTAssertEqual(packed[0], [0.5, 0, 0, 0])
        XCTAssertEqual(packed[1], [1, 2, 0, 0])
        XCTAssertEqual(packed[2], [Float(accent.r), Float(accent.g), Float(accent.b), 1])
        XCTAssertEqual(packed[3], [1, 0, 0, Float(128.0 / 255)])
        XCTAssertEqual(packed[4], .zero)
        XCTAssertEqual(packed[5], [1e6, 0, 0, 0])
        XCTAssertEqual(ShaderArguments(Array(repeating: .int(1), count: 20), palette).values.count, 8)
    }

    func testOnlyAnAnimatedFillAsksForFrames() throws {
        let stage = try Stage("""
        state moving = true
        MetalView("blob", "red", [7], animated: moving).frame(width: 60, height: 60).id("fill")
        """)
        XCTAssertNotNil(stage.nextFrame(at: 5))
        XCTAssertEqual(try stage.seconds("fill"), 0)
        XCTAssertNotNil(stage.nextFrame(at: 5.5))
        XCTAssertEqual(try stage.seconds("fill"), 0.5, accuracy: 1e-9)
        stage.set("moving", .bool(false))
        XCTAssertNil(stage.nextFrame(at: 9))
        XCTAssertEqual(try stage.seconds("fill"), 0.5, accuracy: 1e-9)
        stage.set("moving", .bool(true))
        XCTAssertNotNil(stage.nextFrame(at: 20))
        XCTAssertNotNil(stage.nextFrame(at: 20.25))
        XCTAssertEqual(try stage.seconds("fill"), 0.75, accuracy: 1e-9)
    }

    func testAShaderWithoutADrawingStaysIdle() throws {
        XCTAssertNil(try Stage("MetalView(\"packaged\", animated: true).frame(width: 60, height: 60)").nextFrame(at: 0))
    }

    func testABlobPassesThroughItsKnots() throws {
        let points = try blob([.null, .list([.int(7), .int(3), .double(0.4), .double(1e-9)])]).outline(0, in: CGSize(width: 200, height: 100), at: 0)
        XCTAssertEqual(points.count % 3, 0)
        for knot in 0..<3 {
            let point = points[points.count / 3 * knot], angle = 2 * Double.pi * Double(knot) / 3
            XCTAssertEqual(Double(point.x), 100 + 80 * cos(angle), accuracy: 0.001)
            XCTAssertEqual(Double(point.y), 50 - 40 * sin(angle), accuracy: 0.001)
        }
    }

    func testABlobWavesWithinItsReach() throws {
        let blob = try blob([.null, .list([.int(7)])]), size = CGSize(width: 100, height: 100)
        let radii = blob.outline(0, in: size, at: 1.3).map { hypot(Double($0.x) - 50, Double($0.y) - 50) }
        XCTAssertGreaterThan(try XCTUnwrap(radii.max()) - (try XCTUnwrap(radii.min())), 0.1)
        XCTAssertTrue(radii.allSatisfy { abs($0 - 45) < 1.5 })
        XCTAssertEqual(blob.outline(0, in: size, at: 1.3), blob.outline(0, in: size, at: 1.3))
        XCTAssertNotEqual(blob.outline(0, in: size, at: 1.3), blob.outline(0, in: size, at: 2.6))
    }

    func testBlobLayersAddUpToTheShadersCoverage() throws {
        let blob = try blob([.string("#FF000080"), .null, .list([.int(3), .double(0.1), .double(0.5)])])
        let whole = 0.8 * 128.0 / 255
        var shown = 0.0, uncovered = 1.0
        for layer in 0..<blob.layers {
            shown += blob.opacity(layer, 0.8) * (1 - shown)
            uncovered /= 2
            XCTAssertEqual(shown, whole * (1 - uncovered), accuracy: 1e-6)
        }
    }

    func testBlobLimits() throws {
        let hostile = try blob([.null, .list([.double(1e300), .double(1e9), .double(1e300), .double(1e300)]), .list([.double(1e9), .double(0.4), .double(1e9)])])
        XCTAssertEqual(hostile.layers, 4)
        XCTAssertEqual(hostile.outline(0, in: CGSize(width: 1e9, height: 1e9), at: .infinity).count, 512)
        XCTAssertTrue(hostile.outline(3, in: CGSize(width: 100, height: 100), at: 0).isEmpty)
        XCTAssertEqual(hostile.opacity(1, 1), 0)
        XCTAssertEqual(try blob([.null, .list([.int(0), .int(-5)])]).outline(0, in: .zero, at: 0).count, 48)
    }
}
