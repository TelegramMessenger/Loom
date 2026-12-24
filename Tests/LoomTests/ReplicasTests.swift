import LoomCore
import XCTest

final class ReplicasTests: XCTestCase {
    func testFieldsDefaultsAndLimits() throws {
        XCTAssertNil(LoomReplicas(.null, limit: 64))
        let bare = try XCTUnwrap(LoomReplicas(.int(5), limit: 64))
        XCTAssertEqual([bare.count, Int(bare.scale), Int(bare.x), Int(bare.y)], [5, 1, 0, 0])
        XCTAssertEqual(bare.opacity(4), 1)
        let full = try XCTUnwrap(LoomReplicas(.record(["count": .int(5000), "x": .double(3), "rotation": .double(180), "scale": .double(0.5), "delay": .double(0.1), "alpha": .double(-0.25)]), limit: LoomReplicas.limit(.app)))
        XCTAssertEqual(full.count, 1000)
        XCTAssertEqual(full.rotation, .pi, accuracy: 1e-9)
        XCTAssertEqual(full.delay, 0.1)
        XCTAssertEqual([0, 1, 4, 9].map(full.opacity), [1, 0.75, 0, 0])
        XCTAssertEqual(LoomReplicas(.record(["count": .double(-3)]), limit: 64)?.count, 1)
        XCTAssertEqual(LoomReplicas(.int(900), limit: LoomReplicas.limit(.untrusted))?.count, 64)
    }
}
