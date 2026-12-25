@testable import LoomCore
import XCTest

final class ShaderArgumentsRulesTests: XCTestCase {
    func testLimitsAndInstanceClamping() {
        XCTAssertEqual(LoomShaderArguments.limit(trusted: false), Double(LoomShaderCode.maxUntrustedArgument))
        XCTAssertEqual(LoomShaderArguments.limit(trusted: false, unlimited: true), Double(LoomShaderCode.maxUntrustedArgument))
        XCTAssertEqual(LoomShaderArguments.limit(trusted: true), 1e6)
        XCTAssertEqual(LoomShaderArguments.limit(trusted: true, unlimited: true), Double(Float.greatestFiniteMagnitude))
        XCTAssertEqual(LoomShaderArguments.instanceLimit(trusted: false), LoomShaderCode.maxInstances)
        XCTAssertEqual(LoomShaderArguments.instanceLimit(trusted: true), LoomShaderCode.maxAppInstances)
        XCTAssertEqual(LoomShaderArguments.clampInstanceCount(.nan, trusted: true), 0)
        XCTAssertEqual(LoomShaderArguments.clampInstanceCount(-5, trusted: false), 0)
        XCTAssertEqual(LoomShaderArguments.clampInstanceCount(100_000, trusted: false), LoomShaderCode.maxInstances)
        XCTAssertEqual(LoomShaderArguments.clampInstanceCount(100_000, trusted: true), LoomShaderCode.maxAppInstances)
    }

    func testPackClampsInDoublePrecisionBeforeFloat() {
        let untrusted = LoomShaderArguments.limit(trusted: false)
        let values: [Value] = [
            .double(1e300),
            .double(-1e300),
            .double(.nan),
            .double(.infinity),
            .bool(true),
            .list([.double(1e300), .double(.nan), .int(3), .double(-99), .int(999)]),
            .string("accent"),
            .int(7),
            .int(8),
        ]
        let packed = LoomShaderArguments.pack(values, limit: untrusted) { _ in SIMD4(0.1, 0.2, 0.3, 1.0) }
        XCTAssertEqual(packed.count, 8)
        XCTAssertEqual(packed[0], SIMD4(64, 0, 0, 0))
        XCTAssertEqual(packed[1], SIMD4(-64, 0, 0, 0))
        XCTAssertEqual(packed[2], .zero)
        XCTAssertEqual(packed[3], .zero)
        XCTAssertEqual(packed[4], SIMD4(1, 0, 0, 0))
        XCTAssertEqual(packed[5], SIMD4(64, 0, 3, -64))
        XCTAssertEqual(packed[6], SIMD4(0.1, 0.2, 0.3, 1.0))
        XCTAssertEqual(packed[7], SIMD4(7, 0, 0, 0))

        let scalars = LoomShaderArguments.packScalars(values, limit: LoomShaderArguments.builtinLimit) { _ in SIMD4(1, 0, 0, 1) }
        XCTAssertEqual(scalars.count, 32)
        XCTAssertEqual(scalars[0], 1e6)
        XCTAssertEqual(scalars[4], -1e6)
        XCTAssertEqual(scalars[8], 0)
        XCTAssertEqual(scalars[12], 0)
    }

    func testBlendAndInject() {
        let from = [SIMD4<Float>(0, 10, 20, 30)]
        let to = [SIMD4<Float>(10, 20, 30, 40)]
        XCTAssertEqual(LoomShaderArguments.blend(from, to, 0.5), [SIMD4<Float>(5, 15, 25, 35)])
        var scalars = [Float](repeating: 0, count: 32)
        LoomShaderArguments.inject(SIMD4(1, 2, 3, 4), at: 1, into: &scalars)
        XCTAssertEqual(Array(scalars[4..<8]), [1, 2, 3, 4])
        LoomShaderArguments.inject(SIMD4(9, 9, 9, 9), at: -1, into: &scalars)
        LoomShaderArguments.inject(SIMD4(9, 9, 9, 9), at: 8, into: &scalars)
        XCTAssertEqual(Array(scalars[4..<8]), [1, 2, 3, 4])
    }
}
