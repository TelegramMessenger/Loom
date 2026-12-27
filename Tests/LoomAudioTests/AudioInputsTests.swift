@testable import LoomAudio
import XCTest

final class AudioInputsTests: XCTestCase {
    func testInputsHandOutTheHighestBusOfEachBlockFirst() {
        var inputs = LoomAudioInputs(count: 2)
        XCTAssertEqual([inputs.takeHighest(), inputs.takeHighest()], [1, 0])
        XCTAssertTrue(inputs.isFull)
        XCTAssertEqual([inputs.takeHighest(), inputs.takeHighest()], [3, 2])
        inputs.giveBack(1)
        XCTAssertFalse(inputs.isFull)
        XCTAssertEqual(inputs.takeHighest(), 1)
    }
}
