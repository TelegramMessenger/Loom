import LoomCompiler
import LoomCore
import XCTest

final class ControlReportsTests: XCTestCase {
    private func open(_ view: String) throws -> (LoomRuntime, Element) {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("state v = 0\nstate log = \"\"\nVStack { \(view).id(\"it\") }"))
        runtime.flush()
        return (runtime, try XCTUnwrap(LoomInputLookup.element(id: "it", in: runtime.root)))
    }

    func testAValueGoesToTheBindingOrElseToTheAction() throws {
        var (runtime, e) = try open("Slider(value: $v).onChange { log = log + str(newValue) + \";\" }")
        XCTAssertTrue(runtime.write(.int(3), to: e))
        XCTAssertEqual([runtime.value(of: "v"), runtime.value(of: "log")], [.int(3), .string("3;")])
        XCTAssertTrue(runtime.write(.int(5), to: e, storing: .int(4)))
        XCTAssertEqual([runtime.value(of: "v"), runtime.value(of: "log")], [.int(4), .string("3;5;")])
        (runtime, e) = try open("Slider(0, min: 0, max: 9).onChange { log = log + str(newValue) + \";\" }")
        XCTAssertTrue(runtime.write(.int(3), to: e))
        XCTAssertEqual([runtime.value(of: "v"), runtime.value(of: "log")], [.int(0), .string("3;")])
        (runtime, e) = try open("Slider(0, min: 0, max: 9)")
        XCTAssertFalse(runtime.write(.int(3), to: e))
        XCTAssertEqual(runtime.value(of: "v"), .int(0))
    }

    func testADisabledSliderReportsNoScrubButEndsTheOneItBegan() throws {
        let view = "Slider(value: $v).onScrub { log = log + phase + str(value) + \";\" }"
        var (runtime, e) = try open(view)
        runtime.reportScrub(.move, 0.5, of: e)
        runtime.reportScrub(.end, of: e)
        XCTAssertEqual(runtime.value(of: "log"), .string("move0.5;end;"))
        let action = try XCTUnwrap(e.style.onScrub)
        (runtime, e) = try open(view + ".disabled(true)")
        runtime.reportScrub(.move, 0.5, of: e)
        XCTAssertEqual(runtime.value(of: "log"), .string(""))
        runtime.reportScrub(.end, of: e, to: action)
        XCTAssertEqual(runtime.value(of: "log"), .string("end;"))
    }
}
