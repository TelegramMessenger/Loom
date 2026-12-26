import Foundation
import LoomCompiler
@testable import LoomCore
@testable import LoomDesktop
@testable import LoomRenderer
import XCTest

final class ShaderPointerTests: XCTestCase {
    private static let shaders = """
    shader light \"\"\"
    LOOM_FILL(light) { return half4(half(0.5 + 0.5 * u.args[1].x), half(0.5 + 0.5 * u.args[1].y), half(u.args[1].z), 1.0h); }
    \"\"\"
    shader spark \"\"\"
    LOOM_INSTANCE(spark) { return half4(half(0.5 + 0.5 * u.args[1].x), half(0.5 + 0.5 * u.args[1].y), half(u.args[1].z), 1.0h); }
    \"\"\"
    """

    private final class Stage: PaintStage {

        init(_ modifiers: String, state: String = "") throws {
            let source = "\(ShaderPointerTests.shaders)\n\(state)\nZStack { MetalView(\"light\", args: [0, 0]).frame(width: 40, height: 40).pointerTransform(reference: \"card\", shaderArgument: 1\(modifiers)).id(\"layer\") }.frame(width: 100, height: 100).id(\"card\")"
            try super.init(source, CGSize(width: 100, height: 100), paper: .clear, trust: .app)
            painter.trusted = true
            draw()
        }

        @discardableResult
        func draw(_ changes: [String: Value] = [:]) -> Double? {
            time += 1.0 / 60
            return frame(time, changes)
        }

        func aim(_ x: Double, _ y: Double) { painter.tilts.pointer = CGPoint(x: x, y: y) }

        func settle() -> Int {
            var frames = 0
            while draw() != nil, frames < 400 { frames += 1 }
            return frames
        }

        func light() throws -> SIMD4<Float> {
            var arguments = ShaderArguments([], painter.palette)
            painter.tilts.aim(&arguments, of: try XCTUnwrap(find("layer")))
            return arguments.values[1]
        }
    }

    private func shot(_ view: String, _ steps: [String] = []) throws -> Data {
        let source = "\(Self.shaders)\nZStack { \(view) }.fillWidth().fillHeight().id(\"card\")"
        return try pictureData(source, CGSize(width: 100, height: 100), steps, trust: .app)
    }

    private func checkLight(_ view: (String) -> String, line: UInt = #line) throws {
        let waits = Array(repeating: ["--wait", "0.1"], count: 30).flatMap { $0 }, pointer = ".pointerTransform(reference: \"card\", shaderArgument: 1)"
        let rest = try shot(view("[0, 0, 0, 0]")), lit = try shot(view("[0.5, -0.5, 1, 0]"))
        XCTAssertNotEqual(rest, lit, line: line)
        XCTAssertEqual(try shot(view("[9, 9, 9, 9]") + pointer), rest, line: line)
        XCTAssertEqual(try shot(view("[9, 9, 9, 9]") + pointer, ["--hover", "75,25"] + waits), lit, line: line)
        XCTAssertEqual(try shot(view("[9, 9, 9, 9]") + pointer, ["--hover", "75,25"] + waits + ["--hover", "150,50"] + waits), rest, line: line)
    }

    func testInstancesFollowThePointer() throws {
        try checkLight { "MetalView(\"spark\", args: [0, \($0)], instances: [[\"x\": 20, \"y\": 20, \"width\": 30, \"height\": 30]]).frame(width: 40, height: 40)" }
    }

    func testSuspendedFrozenAndReducedMotionHoldTheLight() throws {
        let stage = try Stage(", suspended: off, frozen: held, roll: 0.25", state: "state off = false\nstate held = false")
        XCTAssertEqual(try stage.light(), SIMD4(0, 0, 0, 0.25))
        stage.aim(75, 25)
        _ = stage.settle()
        stage.draw(["held": .bool(true)])
        stage.aim(25, 25)
        _ = stage.settle()
        XCTAssertEqual(try stage.light(), SIMD4(0.5, -0.5, 1, 0.25))
        stage.draw(["held": .bool(false), "off": .bool(true)])
        _ = stage.settle()
        XCTAssertEqual(try stage.light(), SIMD4(0, 0, 0, 0.25))
        stage.draw(["off": .bool(false)])
        _ = stage.settle()
        XCTAssertEqual(try stage.light(), SIMD4(-0.5, -0.5, 1, 0.25))
        stage.painter.reducesMotion = true
        XCTAssertNil(stage.draw())
        XCTAssertEqual(try stage.light(), SIMD4(0, 0, 0, 0.25))
    }
}
