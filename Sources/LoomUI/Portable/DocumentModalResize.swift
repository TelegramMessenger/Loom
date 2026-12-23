import Foundation
import LoomCore

extension LoomDocumentModal {
    struct Resize: Equatable {
        let size: CGSize
        let animates: Bool

        init(to size: CGSize, animated: Bool, morphOpening: Bool) {
            let plan = evaluate("modalResize", [.double(size.width), .double(size.height), .bool(animated), .bool(morphOpening)])
            self.size = plan.frame("size").size
            animates = plan["animate"] == .bool(true)
        }
    }

    struct Relayout: Equatable {
        let frame: CGRect
        let duration: Double?
        let retargetsMorph: Bool

        init?(from before: CGSize, to page: CGSize, contentSize: @autoclosure () -> CGSize, resizing: Bool, duration: Double?, morphOpening: Bool) {
            guard shouldRelayoutContent(before: before, page: page, contentSize: contentSize(), resizing: resizing) else { return nil }
            frame = CGRect(origin: .zero, size: page)
            self.duration = duration
            retargetsMorph = morphOpening
        }
    }
}
