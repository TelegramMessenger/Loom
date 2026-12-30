import Foundation
import LoomBridge
import LoomCore

final class RowPins {
    private weak var source: Screen?
    private let changes = LoomPinLayers()
    private weak var runtime: LoomRustSession?
    private var elements: [ObjectIdentifier: UInt64] = [:]
    private var generation = -1
    private(set) var moved = false

    var isFollowing: Bool { source != nil }
    private struct Revision: Equatable {
        let scroll, state, layout, rows: Int

        init(_ page: Screen) {
            #if LOOM_PORTABLE
            scroll = page.hostedPage?.scrollGeneration ?? -1
            #else
            scroll = 0
            #endif
            state = page.runtime.changeCount
            layout = page.runtime.layoutRevision
            rows = page.runtime.lazyListGeneration
        }
    }

    private var seen: Revision?
    var lags: Bool { source.map { Revision($0) != seen } ?? false }
    #if LOOM_PORTABLE
    func beginFrame() -> Bool {
        if let page = source?.hostedPage, let id = page.scrolls.first?.identity, let scroll = source?.runtime.projectedElement(instance: id) {
            if let (previous, old) = page.pinScroll, previous == id, scroll.scrollOffset != old { _ = page.settle() }
            page.pinScroll = (id, scroll.scrollOffset)
        }
        moved = false
        return lags || changes.source != (source?.runtime.handle?.id ?? 0) || changes.release != nil
    }
    #endif

    func follow(_ source: Screen?) {
        guard self.source !== source else { return }
        (self.source, seen, generation) = (source, nil, -1)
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

    func begin(_ session: LoomRustSession) -> LoomPinLayers? {
        runtime = session
        moved = false
        guard source != nil || changes.source != 0 else { return nil }
        guard source?.runtime.dirty != true else { seen = nil; return nil }
        changes.source = source?.runtime.handle?.id ?? 0
        seen = source.map(Revision.init)
        return changes
    }

    func presented() {
        moved = changes.changed
        if changes.reset { generation = -1 }
        changes.presented()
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

    func awaitingPlacement(_ e: Element) -> Bool { shift(of: e) == -100_000 }

    func shift(of e: Element) -> CGFloat? { pose(of: e)?.model }

    func pose(of e: Element) -> (model: CGFloat, shift: CGFloat)? {
        guard isFollowing, e.style.rowPin != .null else { return nil }
        guard let id = layer(e), let model = changes.shift(id) else { return (-100_000, -100_000) }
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
