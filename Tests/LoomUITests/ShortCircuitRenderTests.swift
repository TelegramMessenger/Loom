import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ShortCircuitRenderTests: XCTestCase {
    private func shownTexts(_ view: LoomView) -> [String] {
        var out: [String] = []
        view.runtime.root.forEachDescendant { if let layer = $0.renderObject as? TextLayer { out.append(layer.box?.key.text ?? "") } }
        return out
    }

    private func expected(gate: Bool, value: Int, fallback: String?) -> [String] {
        var out: [String] = []
        for i in 0..<40 {
            out.append(gate ? "v\(value + i)" : "off")
            out.append(gate && value * 2 + i > 5 ? "big" : "small")
            out.append(fallback ?? (value > 2 ? "hi" : "lo"))
        }
        return out
    }

    func testTheViewRedrawsWhenTheLeftSideFlips() throws {
        let view = try rendered("""
        state gate = false
        state value = 1
        state fallback = nil
        func label(x) = "v\\(x)"
        VStack(spacing: 1) {
            for i in range(40) {
                Text(gate && label(value + i) != "" ? label(value + i) : "off")
                Text(gate && value * 2 + i > 5 ? "big" : "small")
                Text(fallback ?? (value > 2 ? "hi" : "lo"))
            }
        }
        """, width: 300, height: 4000, encoded: true)
        XCTAssertEqual(shownTexts(view), expected(gate: false, value: 1, fallback: nil))
        var gate = false, value = 1
        var fallback: String?
        let steps: [(String, Value)] = [
            ("value", .int(2)), ("gate", .bool(true)), ("value", .int(3)), ("gate", .bool(false)), ("value", .int(5)),
            ("fallback", .string("f")), ("value", .int(0)), ("gate", .bool(true)), ("fallback", .null), ("value", .int(4)),
        ]
        for round in 0..<3 {
            for (name, new) in steps {
                view.runtime.set(name, new)
                view.updateNow()
                switch name {
                case "gate": gate = new.isTruthy
                case "value": value = new.asInt ?? 0
                default: fallback = new.asString
                }
                XCTAssertEqual(shownTexts(view), expected(gate: gate, value: value, fallback: fallback), "round \(round) after \(name) = \(new)")
            }
        }
    }
}
