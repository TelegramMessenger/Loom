import Foundation
import LoomBridge
import LoomCore

final class RowPins {
    private static let parked: CGFloat = -100_000
    private weak var source: Screen?
    private let changes = LoomPinLayers()
    private weak var runtime: LoomRustSession?
    private var elements: [ObjectIdentifier: UInt64] = [:]
    private var generation = -1, rendering = false
    private(set) var moved = false

    var isFollowing: Bool { source != nil }
    private struct Revision: Equatable {
        let scroll, state, layout, rows: Int
        let source: UInt64

        init(_ page: Screen) {
            #if LOOM_PORTABLE
            scroll = page.hostedPage?.scrollGeneration ?? -1
            #else
            scroll = 0
            #endif
            source = scroll < 0 || page.runtime.dirty ? 0 : page.runtime.handle?.id ?? 0
            state = page.runtime.changeCount
            layout = page.runtime.layoutRevision
            rows = page.runtime.lazyListGeneration
        }
    }

    private var seen: Revision?
    var lags: Bool { source.map(Revision.init) != seen }
    #if LOOM_PORTABLE
    private func observeScroll() {
        guard let source, !source.runtime.dirty, let page = source.hostedPage, let instance = changes.sourceScroll,
              let id = page.scrolls.first(where: { $0.instance == instance })?.identity,
              let scroll = source.runtime.projectedElement(instance: id) else { return }
        if let (previous, old) = page.pinScroll, previous == id, scroll.scrollOffset != old { _ = page.settle() }
        page.pinScroll = (id, scroll.scrollOffset)
    }

    func beginFrame() -> Bool {
        observeScroll()
        moved = false
        return lags || source == nil && changes.source != 0 || changes.release != nil
    }
    #endif

    func follow(_ source: Screen?) {
        guard self.source !== source else { return }
        #if LOOM_PORTABLE
        self.source?.hostedPage?.pinScroll = nil
        #endif
        (self.source, seen, generation) = (source, nil, -1)
        changes.holding = false
        changes.release = nil
        elements.removeAll()
    }

    func hold() {
        changes.release = nil
        changes.holding = true
        seen = nil
    }

    func letGo(duration: Double, timing: LoomTiming) {
        if changes.holding { changes.release = (duration, timing) }
        changes.holding = false
    }

    func render(_ session: LoomRustSession, _ draw: (LoomPinLayers?) -> Bool) -> Bool {
        guard !rendering else { return draw(nil) }
        runtime = session
        moved = false
        if let source, source.runtime.dirty, let root = (session.delegate as? Screen)?.frameRoot,
           source.frameRoot === root, source.frameNumber &+ 1 == root.frameNumber {
            seen = nil
            changes.source = source.runtime.handle?.id ?? 0
        } else {
            seen = source.map(Revision.init)
            guard source != nil || changes.source != 0 else { return draw(nil) }
            changes.source = seen?.source ?? 0
        }
        let previous = changes.sourceScroll
        rendering = true
        defer { rendering = false }
        guard draw(changes) else { return false }
        #if LOOM_PORTABLE
        if previous != changes.sourceScroll { observeScroll() }
        #endif
        moved = changes.changed
        if changes.reset { generation = -1 }
        changes.presented()
        return true
    }

    private func layer(_ e: Element) -> UInt64? {
        guard let runtime else { return nil }
        if generation != runtime.childGeneration {
            generation = runtime.childGeneration
            elements.removeAll(keepingCapacity: true)
            for id in changes.layers.keys {
                if let element = runtime.projectedElement(instance: id) { elements[ObjectIdentifier(element)] = id }
            }
        }
        return elements[ObjectIdentifier(e)]
    }

    func awaitingPlacement(_ e: Element) -> Bool { shift(of: e) == Self.parked }

    func shift(of e: Element) -> CGFloat? { pose(of: e)?.model }

    func pose(of e: Element) -> (model: CGFloat, shift: CGFloat)? {
        guard isFollowing, e.style.rowPin != .null else { return nil }
        guard let id = layer(e), let model = changes.shift(id) else { return (Self.parked, Self.parked) }
        return (model, model + (changes.layers[id]?.motion ?? 0))
    }
}

extension Screen {
    func pinRows(to source: Screen?) {
        painter.rowPins?.follow(source)
        requestHostFrame(188)
    }

    public func holdRowPins() { painter.rowPins?.hold() }

    public func releaseRowPins(duration: Double = 0, timing: LoomTiming = .named("easeOut")) {
        painter.rowPins?.letGo(duration: duration, timing: timing)
        requestHostFrame(189)
    }
}
