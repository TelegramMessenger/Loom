import Foundation

public final class LoomLayoutSession {
    public let runtime: LoomRuntime
    public let engine: LayoutEngine
    public var keptElements: [Element] = []
    public private(set) var rowGeneration = 0
    private let visibleRowsOnly: Bool
    private var placedRows: [PlacedRow] = []

    public init(document: Document, state: [String: Value] = [:], measurer: TextMeasurer,
                environment: LoomEnvironment? = nil, libraries: LoomLibraries? = nil,
                trust: LoomTrust = .untrusted, visibleRowsOnly: Bool = false,
                imageSizes: ((String) -> CGSize?)? = nil) {
        self.visibleRowsOnly = visibleRowsOnly
        runtime = LoomRuntime(document: document, environment: environment, initialState: state,
                              lazy: visibleRowsOnly, libraries: libraries ?? .standard, trust: trust,
                              spanTextLayout: measurer as? LoomSpanTextLayout, imageSizes: imageSizes)
        engine = LayoutEngine(measurer: measurer)
    }

    public func layout(in viewport: CGSize) -> Element {
        update()
        let anchors = placedRowAnchors()
        engine.layout(runtime.root, in: viewport)
        for anchor in anchors { restore(anchor, in: viewport, fromListStart: true) }
        if visibleRowsOnly {
            settleVisibleRows(in: viewport)
            recordPlacedRows(in: viewport)
        }
        return runtime.root
    }

    public func realizeAllRows(containing kinds: Set<NodeKind>) {
        var visited = Set<ObjectIdentifier>()
        while true {
            let pending = runtime.lazyForEaches.filter { visited.insert(ObjectIdentifier($0)).inserted }
            guard !pending.isEmpty else { return }
            for rows in pending where template(rows, contains: kinds) {
                for index in 0..<rows.rowCount { runtime.realize(rows, row: index) }
                rows.orderRealizedRows()
            }
        }
    }

    private func template(_ rows: Element, contains kinds: Set<NodeKind>) -> Bool {
        let nodes = runtime.document.nodes
        var visited = Set<Int32>()
        func contains(_ index: Int32) -> Bool {
            guard visited.insert(index).inserted else { return false }
            let node = nodes[Int(index)]
            return kinds.contains(node.kind) || node.children.contains(where: contains)
        }
        return contains(rows.node)
    }

    private func update() {
        _ = runtime.flush()
        if visibleRowsOnly, realizeRevealedRows() { _ = runtime.flush() }
    }

    private func realizeRevealedRows() -> Bool {
        var changed = false
        for rows in runtime.lazyForEaches where rows.layoutParentKind == .hlist && !rows.isConcealed {
            var node = rows.layoutParent?.layoutParent
            while let current = node, current.kind != .hscroll { node = current.layoutParent }
            if let id = node?.unrealisedRevealId, runtime.realizeRow(withId: id, in: rows) != nil { changed = true }
        }
        return changed
    }

    private func settleVisibleRows(in viewport: CGSize) {
        guard !runtime.lazyForEaches.isEmpty else { return }
        let released = releaseDistantRows(in: viewport)
        var changed = released
        while realizeVisibleRows(in: viewport) || changed {
            changed = false
            rowGeneration &+= 1
            update()
            let anchors = rowAnchors(in: viewport)
            engine.layout(runtime.root, in: viewport)
            for anchor in anchors { restore(anchor, in: viewport, fromListStart: false) }
        }
        if released { runtime.pruneGeometryTargets() }
        runtime.endInsertions()
        for rows in runtime.lazyForEaches { rows.orderRealizedRows() }
    }

    private func realizeVisibleRows(in viewport: CGSize) -> Bool {
        var changed = false
        for rows in runtime.lazyForEaches where rows.rowCount > 0 && !rows.isConcealed {
            let window = RowWindow(rows, in: viewport)
            let offsets = window == nil ? [CGFloat](repeating: 0, count: rows.rowCount) : rows.rowOffsets
            let limit = window.map { $0.top + $0.length * 1.5 } ?? 0
            let needsEstimate = window != nil && rows.estimatedRowHeight == 0 && rows.realizedSpan == nil
            var index = window.map { $0.firstBuiltRow(from: $0.top - $0.length * 0.5) } ?? 0
            while true {
                index = rows.firstUnrealizedLazyRow(from: index, offsets: offsets, limit: limit, forward: true)
                guard index < offsets.count, offsets[index] <= limit, runtime.realize(rows, row: index) != nil else { break }
                changed = true
                if needsEstimate { break }
                index += 1
            }
        }
        return changed
    }

    private func releaseDistantRows(in viewport: CGSize) -> Bool {
        var kept = Set<ObjectIdentifier>()
        for element in keptElements {
            var node: Element? = element
            while let current = node, kept.insert(ObjectIdentifier(current)).inserted { node = current.parent }
        }
        var changed = false
        for rows in runtime.lazyForEaches where !rows.isConcealed {
            guard let window = RowWindow(rows, in: viewport), let span = rows.realizedSpan else { continue }
            let first = window.firstBuiltRow(from: window.top - window.length * 1.5)
            let end = max(first, rows.rowOffsets.upperBound(of: window.top + window.length * 2.5))
            guard span.lowerBound < first || span.upperBound >= end else { continue }
            for row in rows.children {
                guard let index = row.locals.last?.asInt, index < first || index >= end, !kept.contains(ObjectIdentifier(row)), !row.holdsScrolledContent else { continue }
                runtime.unrealize(rows, row: index)
                changed = true
            }
        }
        return changed
    }

    private struct PlacedRow {
        let rows: Element
        let scroll: Element
        let row: Element
        let index: Int
        let origin: CGFloat
        let start: CGFloat
        let listEnd: CGFloat
    }

    private func recordPlacedRows(in viewport: CGSize) {
        placedRows.removeAll(keepingCapacity: true)
        for rows in runtime.lazyForEaches where !rows.isLazyGrid && !rows.isConcealed && !rows.isHorizontalOrNested {
            guard let window = RowWindow(rows, in: viewport), window.length.isFinite, let scroll = window.scroll else { continue }
            for row in rows.children {
                guard let index = row.locals.last?.asInt, rows.rowOffsets.indices.contains(index) else { continue }
                placedRows.append(PlacedRow(rows: rows, scroll: scroll, row: row, index: index, origin: window.origin,
                                            start: rows.rowOffsets[index], listEnd: rows.totalHeight))
            }
        }
    }

    private func placedRowAnchors() -> [RowAnchor] {
        var nearest: [PlacedRow] = []
        for placed in placedRows where !placed.scroll.sticksToBottom {
            let position = placed.origin + placed.start, offset = placed.scroll.scrollOffset.y
            guard position <= offset, offset < placed.origin + placed.listEnd else { continue }
            if let known = nearest.firstIndex(where: { $0.scroll === placed.scroll }) {
                if position >= nearest[known].origin + nearest[known].start { nearest[known] = placed }
            } else {
                nearest.append(placed)
            }
        }
        return nearest.compactMap { placed in
            guard let rows = placed.rows.lazyRows, rows.indices.contains(placed.index), rows[placed.index] === placed.row else { return nil }
            let position = placed.origin + placed.start, offset = placed.scroll.scrollOffset.y
            return RowAnchor(rows: placed.rows, scroll: placed.scroll, row: placed.index, distance: offset - position,
                             position: position, origin: placed.origin, offset: offset)
        }
    }

    private struct RowAnchor {
        let rows: Element
        let scroll: Element
        let row: Int
        let distance: CGFloat
        let position: CGFloat
        let origin: CGFloat
        let offset: CGFloat
    }

    private func rowAnchors(in viewport: CGSize) -> [RowAnchor] {
        var anchors: [RowAnchor] = []
        for rows in runtime.lazyForEaches where !rows.isConcealed {
            guard let window = RowWindow(rows, in: viewport), let scroll = window.scroll, !scroll.sticksToBottom else { continue }
            let row = window.firstBuiltRow(from: window.top)
            let distance = window.top - window.start(of: row)
            guard distance >= 0 else { continue }
            let anchor = RowAnchor(rows: rows, scroll: scroll, row: row, distance: distance, position: window.position(of: row), origin: window.origin, offset: window.scrollOffset)
            if let known = anchors.firstIndex(where: { $0.scroll === scroll }) {
                if distance < anchors[known].distance { anchors[known] = anchor }
            } else {
                anchors.append(anchor)
            }
        }
        return anchors
    }

    private func restore(_ anchor: RowAnchor, in viewport: CGSize, fromListStart: Bool) {
        guard !anchor.rows.isConcealed, let window = RowWindow(anchor.rows, in: viewport), window.scroll === anchor.scroll, anchor.row <= anchor.rows.rowCount else { return }
        let moved = window.position(of: anchor.row) - anchor.position - (fromListStart ? window.origin - anchor.origin : 0)
        let clamped = window.scrollOffset <= anchor.offset && window.scrollOffset >= anchor.scroll.maxScrollOffset - 0.5
        if fromListStart, window.scrollOffset != anchor.offset, !clamped, !anchor.scroll.sticksToBottom { return }
        let target = anchor.offset + moved
        if window.horizontal {
            anchor.scroll.scrollOffset.x = min(max(0, target), max(0, anchor.scroll.contentSize.width - anchor.scroll.frame.width))
        } else {
            anchor.scroll.scrollOffset.y = min(max(0, target), anchor.scroll.maxScrollOffset)
            anchor.scroll.sticksToBottom = anchor.scroll.scrollOffset.y >= anchor.scroll.maxScrollOffset - 0.5
        }
    }
}

public extension Element {
    var textRuns: LoomParsedSpans {
        let s = style
        if s.markdown.isEmpty {
            switch s.spans {
            case .null: return LoomParsedSpans(plain: s.rawText)
            case let .spans(parsed): return parsed
            default: return LoomParsedSpans(LoomSpans.parse(s.spans))
            }
        }
        if s.spans.isNull && s.markdown == LoomRichMarkdown.mode {
            return LoomParsedSpans(LoomRichMarkdown.parse(s.rawText))
        }
        let spans = s.spans.isNull ? Value.spans(LoomParsedSpans(plain: s.rawText)) : s.spans
        return LoomParsedSpans(LoomSpans.parse(spans, markdown: s.markdown, boldInk: s.markdownInk,
                                               linkWeight: s.markdownLink))
    }
}

private struct RowWindow {
    let rows: Element
    let scroll: Element?
    let horizontal: Bool
    let mirroredExtent: CGFloat?
    let origin: CGFloat
    let top: CGFloat
    let length: CGFloat

    init?(_ rows: Element, in viewport: CGSize) {
        guard let list = rows.layoutParent, rows.rowCount > 0, rows.rowOffsets.count == rows.rowCount else { return nil }
        let horizontal = list.kind == .hlist
        let leading = list.style.logicalPadding.leading
        var origin = horizontal ? leading : list.style.padding.top
        var node = list
        var scroll: Element?
        var distorted = false
        while true {
            let style = node.style
            origin += horizontal ? node.frame.minX + style.offsetX : node.frame.minY + style.offsetY
            distorted = distorted || style.rotation != 0 || style.scale != 1 || style.scaleX != 1 || style.scaleY != 1 || style.flipsForRightToLeft
            guard let parent = node.layoutParent else { break }
            if parent.kind == (horizontal ? .hscroll : .scroll) {
                scroll = parent
                break
            }
            node = parent
        }
        let frame = scroll?.frame.size ?? viewport
        let offset = (horizontal ? scroll?.scrollOffset.x : scroll?.scrollOffset.y) ?? 0
        self.rows = rows
        self.scroll = scroll
        self.horizontal = horizontal
        self.origin = origin
        mirroredExtent = horizontal && list.rightToLeft ? list.frame.width - 2 * leading : nil
        length = distorted ? .infinity : horizontal ? frame.width : frame.height
        if distorted { top = 0 } else if let mirroredExtent { top = mirroredExtent - offset + origin - length } else { top = offset - origin }
    }

    var scrollOffset: CGFloat { (horizontal ? scroll?.scrollOffset.x : scroll?.scrollOffset.y) ?? 0 }

    func firstRow(from position: CGFloat) -> Int {
        let row = max(0, rows.rowOffsets.upperBound(of: position) - 1)
        return rows.isLazyGrid ? rows.gridRowStart(row) : row
    }

    func firstBuiltRow(from position: CGFloat) -> Int { position >= rows.totalHeight && rows.totalHeight > 0 ? rows.rowCount : firstRow(from: position) }

    func start(of row: Int) -> CGFloat { row < rows.rowCount ? rows.rowOffsets[row] : rows.totalHeight }

    func position(of row: Int) -> CGFloat { mirroredExtent.map { origin + $0 - start(of: row) } ?? origin + start(of: row) }
}

private extension Element {
    var isConcealed: Bool {
        var node: Element? = self
        while let current = node {
            if current.style.hidden { return true }
            node = current.parent
        }
        return isInactiveAlternative
    }

    var isHorizontalOrNested: Bool {
        guard let list = layoutParent, list.kind != .hlist else { return true }
        var node = list.parent
        while let current = node, current.kind != .scroll {
            if current.isLazy { return true }
            node = current.parent
        }
        return false
    }

    var holdsScrolledContent: Bool {
        var found = false
        forEachDescendant { found = found || $0.kind.isScroll && !$0.restsAtItsStart }
        return found
    }

    private var restsAtItsStart: Bool {
        guard revealed.id == nil else { return false }
        if kind == .hscroll, rightToLeft { return scrollOffset.x >= contentSize.width - frame.width }
        return anchorsBottom ? sticksToBottom : scrollOffset == .zero
    }

    func orderRealizedRows() {
        func index(_ row: Element) -> Int { row.locals.last?.asInt ?? 0 }
        guard zip(storedChildren, storedChildren.dropFirst()).contains(where: { index($0) > index($1) }) else { return }
        storedChildren.sort { index($0) < index($1) }
    }
}
