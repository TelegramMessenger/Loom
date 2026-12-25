import Foundation
import LoomCore

struct DragGesture {
    private(set) var view: HeldView?
    private let start: CGPoint
    private let grab: CGPoint
    var active = false
    private var reported = false
    private var samples = LoomDragSamples()

    init(_ view: HeldView?, at start: CGPoint, grab: CGPoint, time: Double) {
        self.view = view
        self.start = start
        self.grab = grab
        samples.add(start, at: time)
    }

    public var element: Element? { view?.element }
    var last: CGPoint? { samples.last }

    @discardableResult
    mutating func follow(in runtime: LoomRuntime) -> Element? { view?.follow(in: runtime) }

    mutating func sample(_ p: CGPoint, at time: Double) { samples.add(p, at: time) }

    func moved(to p: CGPoint, by threshold: CGFloat) -> Bool { LoomPressTravel.reaches(p, from: start, threshold: threshold) }

    mutating func arguments(_ e: Element, to p: CGPoint, ended: Bool, time: Double, modifiers: Value) -> [Value] {
        let v = samples.velocity(at: time), side: CGFloat = e.rightToLeft ? -1 : 1, began = !reported
        reported = true
        return [.double(Double(side * (p.x - start.x))), .double(Double(p.y - start.y)), .bool(ended),
                .double(Double(e.rightToLeft ? e.frame.width - grab.x : grab.x)), .double(Double(grab.y)),
                .double(Double(side * v.x)), .double(Double(v.y)), .bool(began), modifiers]
    }
}

extension Screen {
    public func scrollsContent(at p: CGPoint) -> Bool { hit(p, \.scrollsContent) != nil }

    public func fingerReach(at p: CGPoint, isInScroll: Bool) -> LoomFingerReach {
        if showsMenu { return .scrolls }
        if let child = child(p) { return child.fingerReach(at: child.local(p), isInScroll: isInScroll || scrollsContent(at: p)) }
        return LoomFingerReach(isInScroll: isInScroll, isInteractive: Self.interactive) { hit(p, $0)?.element }
    }

    public func liftHeldRow() {
        if let pressedChild { return pressedChild.liftHeldRow() }
        guard let reorder, reorder.drag.hold, !reorder.drag.isActive, reorder.drag.finishHold() else { return }
        reorder.cancelHold?()
        liftRow(reorder)
    }
}
