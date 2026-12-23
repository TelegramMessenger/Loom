import Foundation
import LoomCoreAnimation

public struct LoomMatchedPlace: Equatable {
    public var frame: CGRect
    public var radii: SIMD4<Double>
    public var opacity: Double

    public init(frame: CGRect, radii: SIMD4<Double> = .zero, opacity: Double = 1) {
        self.frame = frame
        self.radii = radii
        self.opacity = opacity
    }
}

public struct LoomMatchedArrival {
    public let source: LoomMatchedPlace
    public let curve: LoomCurve
}

extension LoomCurve {
    package static let standard = LoomCurve.spring(response: 0.5, bounce: 0)

    package static func matched(own: LoomCurve?, duration: Double, update: Double) -> LoomCurve? {
        guard duration > 0 || update > 0 else { return nil }
        return own ?? (duration > 0 ? .standard : LoomCurve(kind: .timing("default"), duration: update, delay: 0))
    }
}

public final class LoomMatchedElements {
    private final class Entry {
        let element: Element
        let link: ElementLink
        var id: String
        var place = LoomMatchedPlace(frame: .zero)
        var frame = 0
        var order = 0

        init(_ element: Element) {
            self.element = element
            link = element.link
            id = element.style.matchedGeometry
        }
    }

    private let nodes: Set<Int32>
    private var entries: [ObjectIdentifier: Entry] = [:]
    private var departed: [String: LoomMatchedPlace]?
    private var scrolledRows = Set<ObjectIdentifier>()
    private var update = (duration: 0.0, curve: LoomCurve?.none)
    private var root: Element?
    private var frame = 0
    private var order = 0

    public init?(_ document: Document) {
        nodes = Set(document.nodes.indices.lazy.filter { document.nodes[$0].props.contains { $0.key == .matchedGeometry } }.map(Int32.init))
        if nodes.isEmpty { return nil }
    }

    public func covers(_ element: Element) -> Bool { nodes.contains(element.node) }

    public var updateCurve: LoomCurve? {
        update.duration > 0 ? update.curve ?? LoomCurve(kind: .timing("easeOut"), duration: update.duration, delay: 0) : nil
    }

    func note(_ result: UpdateResult) {
        guard result.animation > 0 else { return }
        update = (max(update.duration, result.animation), result.animationCurve ?? update.curve)
    }

    func noteRealized(_ row: Element) {
        if !row.dirty.contains(.inserted) { scrolledRows.insert(ObjectIdentifier(row)) }
    }

    public func begin(_ root: Element) {
        frame += 1
        order = 0
        self.root = root
    }

    public func isNew(_ element: Element) -> Bool {
        let key = ObjectIdentifier(element)
        if let known = entries[key], known.link === element.link {
            known.id = element.style.matchedGeometry
            return false
        }
        entries[key] = Entry(element)
        return true
    }

    public func arrival(of element: Element, reducesMotion: Bool = false) -> LoomMatchedArrival? {
        let style = element.style
        guard !reducesMotion, let curve = LoomCurve.matched(own: style.animationCurve, duration: style.animation, update: update.duration), curve.duration > 0,
              !isInScrolledRow(element), let source = takeDeparted(style.matchedGeometry) else { return nil }
        return LoomMatchedArrival(source: source, curve: curve)
    }

    public func show(_ element: Element, at place: LoomMatchedPlace) {
        guard let entry = entries[ObjectIdentifier(element)] else { return }
        order += 1
        (entry.place, entry.frame, entry.order) = (place, frame, order)
    }

    public func finish() {
        for (key, entry) in entries where entry.frame != frame && !isAttached(entry.element) { entries[key] = nil }
        departed = nil
        root = nil
        update = (0, nil)
        scrolledRows.removeAll(keepingCapacity: true)
    }

    private func takeDeparted(_ id: String) -> LoomMatchedPlace? {
        if departed == nil {
            var last: [String: Entry] = [:]
            for entry in entries.values where !entry.id.isEmpty && entry.frame > 0 && entry.frame == frame - 1 && !isAttached(entry.element) {
                if let other = last[entry.id], other.order > entry.order { continue }
                last[entry.id] = entry
            }
            departed = last.mapValues(\.place)
        }
        return departed?.removeValue(forKey: id)
    }

    private func isAttached(_ element: Element) -> Bool {
        var top = element
        while let parent = top.parent { top = parent }
        return top === root
    }

    private func isInScrolledRow(_ element: Element) -> Bool {
        guard !scrolledRows.isEmpty else { return false }
        var node: Element? = element
        while let current = node {
            if scrolledRows.contains(ObjectIdentifier(current)) { return true }
            node = current.parent
        }
        return false
    }
}
