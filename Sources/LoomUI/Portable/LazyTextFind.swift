import Foundation
import LoomBridge
import LoomCore

protocol LoomPageRows {
    func heldPosition(_ scroll: Element) -> LoomView.LoomScrollPosition?
    func holdPosition(_ position: LoomView.LoomScrollPosition?, _ scroll: Element?, _ update: Bool, _ once: Bool)
}
public enum LoomLazyTextFindStatus: Equatable, Sendable { case searching, complete, incomplete, invalidated, cancelled }
public struct LoomTextFindLocation: Hashable { fileprivate let place: Value }
public struct LoomLazyTextMatch: Hashable { fileprivate let search: UUID, index: Int }

private struct LoomTextFindFacts: Equatable {
    let theme: Int, revealed: UInt64, size: CGSize
    init?(of view: LoomView) {
        guard view.trust == .app, !view.hasPendingUpdate, !view.isHiddenOrHasHiddenAncestor, view.interactionHidden.isEmpty else { return nil }
        (theme, revealed, size) = (view.theme.identity, view.textVisibilityGeneration, view.bounds.size)
    }
}

final class LoomLazyTextFindRows {
    private let page: LoomBridgeObject
    fileprivate init(_ page: LoomBridgeObject) { self.page = page }
    deinit { _ = page.observe([.string("findEnd"), .null]) }
}

public final class LoomLazyTextSearch {
    public typealias Status = LoomLazyTextFindStatus
    public private(set) var matches: [LoomLazyTextMatch] = [], status = Status.searching, processedRows = 0
    public let totalRows: Int
    public var isCurrent: Bool { precondition(Thread.isMainThread); return validate() }
    private weak var view: LoomView?, list: Element?
    let id: Int
    private let page: LoomBridgeObject, key = UUID(), facts: LoomTextFindFacts, projection: LoomTextFindProjection
    private var retainsSelection = false

    fileprivate init?(_ view: LoomView, _ list: Element, _ query: String, _ projection: LoomTextFindProjection) {
        guard let facts = LoomTextFindFacts(of: view), let page = view.pageToFind() else { return nil }
        let keeps = view.onRenderedTextInvalidated != nil && projection.evaluate == nil && projection.image == nil
        let environment = view.runtime.environment
        let basis: Value = keeps ? .list([.int(facts.theme), .int(Int(truncatingIfNeeded: facts.revealed)), .int(LoomTextMetrics.fontsRevision), .double(view.layoutEngine.scale),
                                          .string(environment?.loomLocale.identifier ?? ""), .string(environment?.loomTimeZone.identifier ?? "")]) : .null
        var selected = view.activeTextSelection?.element
        while let row = selected, let parent = row.parent, parent !== list { selected = parent }
        guard var reply = page.observe([.string("findOpen"), .int(Int(list.node)), .string(query), basis, .bool(LoomView.typesetsElements), selected.flatMap { $0.parent === list ? $0.key : nil } ?? .null]),
              let id = reply.count(), let count = reply.count() else { return nil }
        (self.view, self.list, self.page, self.id, self.facts, self.projection, totalRows) = (view, list, page, id, facts, projection, count)
        if query.isEmpty { status = .complete }
        (retainsSelection, view.activeTextSearches) = (true, view.activeTextSearches + 1)
        if keeps, view.textFindRows == nil { view.textFindRows = LoomLazyTextFindRows(page) }
    }

    deinit {
        _ = page.observe([.string("findEnd"), .int(id)])
        guard retainsSelection else { return }
        if Thread.isMainThread { view?.activeTextSearches -= 1 }
        else { DispatchQueue.main.async { [weak view] in view?.activeTextSearches -= 1 } }
    }

    private func ask(_ name: String, _ arguments: Value...) -> LoomRustReader? { page.observe([.string(name), .int(id)] + arguments) }

    private func end(_ status: Status) {
        self.status = status
        matches.removeAll()
        guard retainsSelection, status != .incomplete else { return }
        retainsSelection = false
        view?.activeTextSearches -= 1
        _ = page.observe([.string("findEnd"), .int(id)])
    }

    private func holdsFacts() -> Bool {
        guard status != .cancelled, status != .invalidated else { return false }
        if let view, list != nil, view.runtime.pageSession?.handle === page, LoomTextFindFacts(of: view) == facts { return true }
        end(.invalidated)
        return false
    }

    private func validate() -> Bool {
        guard holdsFacts() else { return false }
        if ask("findRows", .int(0)) != nil { return true }
        end(.invalidated)
        return false
    }

    private func take(_ reply: inout LoomRustReader) -> Bool {
        guard let code = reply.byte(), let processed = reply.count(), let count = reply.count() else { return false }
        (status, processedRows) = (code == 0 ? .searching : code == 1 ? .complete : .incomplete, processed)
        matches += (matches.count..<max(count, matches.count)).map { LoomLazyTextMatch(search: key, index: $0) }
        return true
    }

    public func advance(maximumRows: Int = 8) {
        precondition(Thread.isMainThread)
        guard status == .searching, holdsFacts(), let view, let list else { return }
        let environment = LoomFindProjectionEnvironment(functions: view.runtime.document.functions, projection: projection, live: view.runtime.environment)
        guard let text = view.searchMeasurer(projection) else { return end(.incomplete) }
        guard var reply = view.runtime.pageSession?.searchRows([.string("findRows"), .int(id), .int(max(1, maximumRows))], environment: environment, text: text),
              holdsFacts(), take(&reply) else { return end(.invalidated) }
        guard !reply.isAtEnd else { return }
        guard let glyphs = view.readFoundRows(&reply, of: list, projection, by: text), holdsFacts(),
              var answer = ask("findGlyphs", .list(glyphs)), take(&answer) else { return end(.invalidated) }
    }

    public func cancel() { precondition(Thread.isMainThread); end(.cancelled) }

    public func location(of match: LoomLazyTextMatch) -> LoomTextFindLocation? {
        precondition(Thread.isMainThread)
        guard match.search == key, matches.indices.contains(match.index), var reply = ask("findPlace", .int(match.index)) else { return nil }
        return reply.value().map(LoomTextFindLocation.init)
    }

    public func match(at location: LoomTextFindLocation) -> LoomLazyTextMatch? {
        precondition(Thread.isMainThread)
        guard validate(), var reply = ask("findPlace", location.place), let index = reply.count(), matches.indices.contains(index) else { return nil }
        return matches[index]
    }

    @discardableResult
    public func reveal(_ match: LoomLazyTextMatch) -> LoomRenderedTextMatch? {
        precondition(Thread.isMainThread)
        guard validate(), match.search == key, matches.indices.contains(match.index), let view, let list, var target = ask("findTarget", .int(match.index)),
              view.showFoundRow(&target, of: list), let shown = renderedMatch(match, in: view.renderedTextSnapshot()), view.reveal(shown) else { return nil }
        return renderedMatch(match, in: view.renderedTextSnapshot())
    }

    public func renderedMatch(_ match: LoomLazyTextMatch, in snapshot: LoomRenderedTextSnapshot) -> LoomRenderedTextMatch? {
        precondition(Thread.isMainThread)
        guard validate(), match.search == key, matches.indices.contains(match.index), let view, view.isCurrent(snapshot), let texts = snapshot.texts,
              var reply = ask("findShown", .int(match.index), .int(texts.generation)) else { return nil }
        return LoomRenderedTextMatch(&reply, in: snapshot)
    }
}

extension LoomView {
    var rowPage: LoomPageRows? {
        #if os(macOS) && !LOOM_PORTABLE
        if let page = rustPage, page.isLive { return page }
        #endif
        return nil
    }
    public func makeTextSearch(in target: Element? = nil, query: String, projection: LoomTextFindProjection = LoomTextFindProjection()) -> LoomLazyTextSearch? {
        precondition(Thread.isMainThread)
        guard !runtime.hasLazyRowResources, let list = target ?? pageLists.first(where: { $0.layoutParent?.kind == .list }) else { return nil }
        return LoomLazyTextSearch(self, list, query, projection)
    }
}
