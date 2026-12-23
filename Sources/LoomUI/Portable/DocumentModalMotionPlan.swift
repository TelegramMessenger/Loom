import Foundation
import LoomCore

public enum LoomDocumentModalCarrier: String, Equatable, CaseIterable {
    case chrome
    case box
    case content
    case flight

    public var motionID: String {
        "modal.motion." + rawValue
    }
}

public enum LoomDocumentModalMotionPlan {
    public static func doneCarrier(from movesValue: Value?) -> String? {
        guard case let .record(moves)? = movesValue else { return nil }
        return moves["done"]?.asString
    }

    public static func run(
        carriers: [LoomDocumentModalCarrier],
        movesValue: Value?,
        completion: (() -> Void)?,
        apply: (LoomDocumentModalCarrier, String, (() -> Void)?) -> Bool
    ) {
        let done = doneCarrier(from: movesValue)
        var pending = completion
        for carrier in carriers {
            let ends = carrier.rawValue == done
            let applied = apply(carrier, carrier.motionID, ends ? pending : nil)
            if applied, ends {
                pending = nil
            }
        }
        pending?()
    }
}
