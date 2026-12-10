import LoomUICore
import XCTest
#if canImport(QuartzCore)
import QuartzCore
#endif

final class MediaTimingFunctionTests: XCTestCase {
    private let names: [LoomMediaTimingFunctionName] = [.linear, .easeIn, .easeOut, .easeInEaseOut, .default]

    private func points(_ f: LoomMediaTimingFunction) -> [[Float]] {
        (0...3).map { index in
            var values: [Float] = [9, 9]
            f.getControlPoint(at: index, values: &values)
            return values
        }
    }

    func testNamedCurvesHaveTheStandardControlPoints() {
        XCTAssertEqual(points(LoomMediaTimingFunction(name: .linear)), [[0, 0], [0, 0], [1, 1], [1, 1]])
        XCTAssertEqual(points(LoomMediaTimingFunction(name: .easeIn)), [[0, 0], [0.42, 0], [1, 1], [1, 1]])
        XCTAssertEqual(points(LoomMediaTimingFunction(name: .easeOut)), [[0, 0], [0, 0], [0.58, 1], [1, 1]])
        XCTAssertEqual(points(LoomMediaTimingFunction(name: .easeInEaseOut)), [[0, 0], [0.42, 0], [0.58, 1], [1, 1]])
        XCTAssertEqual(points(LoomMediaTimingFunction(name: .default)), [[0, 0], [0.25, 0.1], [0.25, 1], [1, 1]])
    }

    func testEqualityFollowsTheControlPoints() {
        let named = LoomMediaTimingFunction(name: .easeOut)
        let built = LoomMediaTimingFunction(controlPoints: 0, 0, 0.58, 1)
        XCTAssertEqual(named, built)
        XCTAssertEqual(named.hashValue, built.hashValue)
        XCTAssertNotEqual(named, LoomMediaTimingFunction(name: .easeIn))
    }

    func testNamesAreCoreAnimationsRawValues() {
        XCTAssertEqual(names.map(\.rawValue), ["linear", "easeIn", "easeOut", "easeInEaseOut", "default"])
    }

    #if canImport(QuartzCore)
    func testEveryNameMatchesCoreAnimation() {
        for name in names {
            let ca = CAMediaTimingFunction(name: CAMediaTimingFunctionName(rawValue: name.rawValue))
            let expected: [[Float]] = (0...3).map { index in
                var values: [Float] = [9, 9]
                ca.getControlPoint(at: index, values: &values)
                return values
            }
            XCTAssertEqual(points(LoomMediaTimingFunction(name: name)), expected, name.rawValue)
        }
    }

    func testEqualityAgreesWithCoreAnimation() {
        let pairs: [(LoomMediaTimingFunctionName, [Float])] = [(.easeOut, [0, 0, 0.58, 1]), (.easeIn, [0, 0, 0.58, 1]), (.default, [0.25, 0.1, 0.25, 1])]
        for (name, p) in pairs {
            let ca = CAMediaTimingFunction(name: CAMediaTimingFunctionName(rawValue: name.rawValue)) == CAMediaTimingFunction(controlPoints: p[0], p[1], p[2], p[3])
            let loom = LoomMediaTimingFunction(name: name) == LoomMediaTimingFunction(controlPoints: p[0], p[1], p[2], p[3])
            XCTAssertEqual(loom, ca, name.rawValue)
        }
    }
    #endif
}
