import LoomCompiler
@testable import LoomCore
import XCTest

final class ShaderMachineTests: XCTestCase {
    func machine(_ source: String) throws -> LoomShaderMachine {
        try LoomShaderMachine(try LoomShaderLanguage.compile(source, name: "s"))
    }

    func testTheCostCountsEveryStatementAndCall() throws {
        func cost(_ body: String) throws -> Double { try machine("static float4 keep(float4 v) { return v; } LOOM_FILL(s) { float4 a = 1, b = 0; bool on = true; \(body) return half4(a); }").cost }
        let empty = try cost(""), line = "a = b; b = a; if (on) { a = b; } "
        XCTAssertGreaterThanOrEqual(try cost(line) - empty, 16)
        XCTAssertGreaterThanOrEqual(try cost("for (int i = 0; i < 1000; i++) { \(line) }") - empty, 16_000)
        XCTAssertGreaterThanOrEqual(try cost("for (int i = 0; i < 1000; i++) { a = keep(b); }") - empty, 10_000)
        let identity = "float4x4 m = float4x4(float4(1, 0, 0, 0), float4(0, 1, 0, 0), float4(0, 0, 1, 0), float4(0, 0, 0, 1)); ", made = try cost(identity)
        XCTAssertGreaterThanOrEqual(try cost(identity + "m = m * m;") - made, 64)
        XCTAssertGreaterThanOrEqual(try cost(identity + "a.x = determinant(m);") - made, 100)
    }

    func testTheDeterminantOfFourColumns() throws {
        let m = try machine("LOOM_FILL(s) { return half4(determinant(float4x4(u.args[0], u.args[1], u.args[2], u.args[3]))); }")
        for (columns, expected) in [([[1, 2, 3, 4], [5, 6, 7, 8], [2, 6, 4, 8], [3, 1, 1, 2]], 72), ([[2, 0, 0, 0], [0, 3, 0, 0], [0, 0, 4, 0], [0, 0, 0, 5]], 120), ([[0, 1, 0, 0], [1, 0, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]], -1)] as [([[Float]], Float)] {
            for (i, column) in columns.enumerated() { m.setArgument(i, SIMD4(column)) }
            XCTAssertEqual(m.run().x, expected, accuracy: 0.001)
        }
    }

    func testControlFlowCallsAndArrays() throws {
        let m = try machine("""
        constant float weights[4] = {1, 2, 3, 4};
        static float twice(float x) { return x * 2; }
        static float pick(int i) { const float local[3] = {10, 20, 30}; return local[i]; }
        LOOM_FILL(s) {
            float sum = 0;
            for (int i = 0; i < 10; i++) {
                if (i == 1) { continue; }
                if (i == 4) { break; }
                sum += weights[i];
            }
            float3 v = float3(1, 2, 3);
            v.zx = v.xz;
            float2x2 m = float2x2(float2(1, 2), float2(3, 4));
            float2 w = m * float2(1, 1);
            return half4(sum, twice(twice(v.x)) + pick(7), w.x + w.y, position.x + u.args[1].y);
        }
        """)
        m.set(.position, SIMD4(5, 6, 0, 0))
        m.setArgument(1, SIMD4(0, 0.5, 0, 0))
        XCTAssertEqual(m.run(), SIMD4(8, 42, 10, 5.5))
    }

    func testIntegersWrapLikeTheGPU() throws {
        let m = try machine("""
        LOOM_FILL(s) {
            uint h = 4000000000u * 3u;
            int d = 7 / (int(position.x) - 5);
            int r = -7 % 3;
            uint shifted = 1u << 33;
            return half4(float(h % 1000u), float(d), float(r), float(shifted));
        }
        """)
        m.set(.position, SIMD4(5, 0, 0, 0))
        let out = m.run()
        XCTAssertEqual(out[0], Float((UInt32(4_000_000_000) &* 3) % 1000))
        XCTAssertEqual(out[1], 7)
        XCTAssertEqual(out[2], -1)
        XCTAssertEqual(out[3], 2)
    }

    private func chain(_ branches: [Int]) -> LoomShaderProgram {
        let functions = branches.enumerated().map { i, count in
            let one = LoomShaderExpr.construct(.float4, [.float(1)])
            let inner: [LoomShaderStmt] = [.result(i == 0 ? one : .call(i - 1, []))]
            let body = (0 ..< count).reduce(inner) { body, _ in [.branch(.bool(true), body, []), .result(one)] }
            return LoomShaderFunction(parameters: 0, locals: [], returns: .float4, body: body)
        }
        return LoomShaderProgram(kind: .fill, globals: [], globalValues: [], functions: functions)
    }

    func testAChainOfCallsInsideBranchesIsRefused() throws {
        let long = chain(Array(repeating: 40, count: 128))
        XCTAssertNoThrow(try long.validate())
        XCTAssertThrowsError(try LoomShaderMachine(long))
    }

    func testTheDeepestProgramRunsInTheStackOfAWorker() throws {
        var branches = [40]
        while (try? LoomShaderMachine(chain(branches + [0]))) != nil { branches.append(0) }
        XCTAssertGreaterThan(branches.count, 80)
        let machine = try LoomShaderMachine(chain(branches)), done = expectation(description: "drawn")
        let thread = Thread {
            XCTAssertEqual(machine.run(), SIMD4(1, 1, 1, 1))
            done.fulfill()
        }
        thread.stackSize = 1 << 20
        thread.start()
        wait(for: [done], timeout: 10)
    }

    func testBuiltInCorpusRunsOnTheCPU() throws {
        for (name, source) in try ShaderLanguageTests.builtInCorpus() {
            guard let program = try? LoomShaderLanguage.compile(source, name: name) else { continue }
            let m = try LoomShaderMachine(program)
            m.sampler = { _, uv, _ in SIMD4(uv.x, uv.y, 0, 1) }
            m.set(.size, SIMD4(64, 32, 0, 0))
            m.set(.scale, SIMD4(2, 0, 0, 0))
            m.set(.time, SIMD4(0.5, 0, 0, 0))
            for i in 0 ..< 8 { m.setArgument(i, SIMD4(0.3, 0.6, 0.9, 1)) }
            for y in stride(from: 0, to: 32, by: 7) {
                for x in stride(from: 0, to: 64, by: 9) {
                    m.set(.position, SIMD4(Float(x), Float(y), 0, 0))
                    m.set(.color, SIMD4(0.2, 0.4, 0.6, 1))
                    let v = m.run()
                    XCTAssertFalse(v.x.isNaN || v.w.isNaN, "\(name) \(x),\(y)")
                }
            }
        }
    }
}
