import XCTest
@testable import LoomCore

final class PropKeyReservedRangeTests: XCTestCase {
    func testNoKeyTakesAReservedRawValueOrName() {
        let largest = PropKey.allCases.map { Int($0.rawValue) }.max() ?? 0
        for reserved in PropKey.reservedRawValues {
            XCTAssertGreaterThan(reserved.rawValue, largest, "\(reserved.name) is reserved at \(reserved.rawValue)")
            XCTAssertNil(PropKey.named(reserved.name), "\(reserved.name) is reserved for ios-port's key of that name")
        }
        XCTAssertEqual(PropKey.reservedRawValues.map(\.rawValue), Array(257...262))
    }
}
