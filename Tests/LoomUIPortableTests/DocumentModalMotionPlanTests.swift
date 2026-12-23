import XCTest
@testable import LoomUI
import LoomCore

final class DocumentModalMotionPlanTests: XCTestCase {
    func testDoneCarrierParsing() {
        XCTAssertNil(LoomDocumentModalMotionPlan.doneCarrier(from: nil))
        XCTAssertNil(LoomDocumentModalMotionPlan.doneCarrier(from: .null))
        XCTAssertNil(LoomDocumentModalMotionPlan.doneCarrier(from: .record(["done": .int(1)])))
        XCTAssertEqual(LoomDocumentModalMotionPlan.doneCarrier(from: .record(["done": .string("box")])), "box")
        XCTAssertEqual(LoomDocumentModalCarrier.chrome.motionID, "modal.motion.chrome")
        XCTAssertEqual(LoomDocumentModalCarrier.flight.motionID, "modal.motion.flight")
    }

    func testCompletionTransfersWhenDoneCarrierApplies() {
        var appliedIDs: [String] = []
        var capturedEnd: (() -> Void)?
        var completions = 0
        LoomDocumentModalMotionPlan.run(
            carriers: [.chrome, .box, .content],
            movesValue: .record(["done": .string("box")]),
            completion: { completions += 1 }
        ) { carrier, id, end in
            appliedIDs.append(id)
            if carrier == .box {
                capturedEnd = end
                return true
            }
            XCTAssertNil(end)
            return true
        }
        XCTAssertEqual(appliedIDs, ["modal.motion.chrome", "modal.motion.box", "modal.motion.content"])
        XCTAssertEqual(completions, 0)
        capturedEnd?()
        XCTAssertEqual(completions, 1)
    }

    func testCompletionRunsImmediatelyWhenDoneCarrierMissingOrRejected() {
        var completions = 0
        LoomDocumentModalMotionPlan.run(
            carriers: [.chrome, .box],
            movesValue: .record(["done": .string("content")]),
            completion: { completions += 1 }
        ) { _, _, end in
            XCTAssertNil(end)
            return true
        }
        XCTAssertEqual(completions, 1)

        var rejectedCompletions = 0
        LoomDocumentModalMotionPlan.run(
            carriers: [.chrome, .box],
            movesValue: .record(["done": .string("box")]),
            completion: { rejectedCompletions += 1 }
        ) { _, _, _ in
            false
        }
        XCTAssertEqual(rejectedCompletions, 1)
    }
}
