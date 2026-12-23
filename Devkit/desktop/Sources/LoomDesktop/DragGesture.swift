import Foundation
import LoomCore

struct DragGesture {
    private(set) weak var element: Element?
    private let start: CGPoint
    private let grab: CGPoint
    var active = false
    private var reported = false
    private var samples = LoomDragSamples()

    init(_ element: Element?, at start: CGPoint, grab: CGPoint, time: Double) {
        self.element = element
        self.start = start
        self.grab = grab
        samples.add(start, at: time)
    }

    var last: CGPoint? { samples.last }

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
