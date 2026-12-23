import Foundation
import LoomCore

extension Screen {
    private static let tapAdvice = LoomElementReach.Advice(outside: "scroll to it with --scroll or choose a larger --size", clipped: "scroll to it with --scroll")

    private func reach(_ id: String, to act: String) throws -> LoomElementReach {
        var found: Element? = runtime.root.style.id == id ? runtime.root : nil
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        guard let found else { throw Failure("cannot \(act) #\(id): no element has this id") }
        return LoomElementReach(found, in: CGRect(origin: .zero, size: size)) { self.window($0).bounds(CGRect(origin: .zero, size: $0.frame.size)) }
    }

    func elementCut(_ id: String, scale: Double) throws -> LoomRasterPlan.Pixels {
        let reach = try reach(id, to: "save a picture of")
        guard let cut = LoomRasterPlan.cut(reach.visibleFrame, from: size, scale: CGFloat(scale)) else {
            throw Failure("cannot save a picture of #\(id): \(reach.hiddenReason(Self.tapAdvice) ?? "it has no visible pixels")")
        }
        return cut
    }

    func tapPoint(_ id: String) throws -> CGPoint {
        let reach = try reach(id, to: "tap")
        if let problem = reach.tapProblem(Self.tapAdvice, responds: Self.interactive) { throw Failure("cannot tap #\(id): \(problem)") }
        let shown = reach.visibleFrame
        return CGPoint(x: shown.midX, y: shown.midY)
    }
}
