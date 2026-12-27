import LoomCompiler
import LoomCore

extension LibraryBrowserState {
    func listValues(dark: Bool) -> [(String, Value)] {
        let ink = CodeEditorInk(isDark: dark)
        var order: [Value] = []
        let list = rows.enumerated().map { index, row -> Value in
            switch row {
            case let .header(title, count, _, _):
                return ["id": .string("h\(index)"), "header": true, "title": .string(title.uppercased()), "count": .int(count), "imported": row.badge.map { ink.badge($0.text, $0.tint, .subtle) } ?? .null]
            case let .entry(entry, _, _):
                order.append(.int(index))
                let line = EditorEntryRow(entry)
                return ["id": .string("e\(index)"), "header": false, "kind": ink.badge(line.badge, line.tint), "name": .string(entry.name), "summary": .string(line.summary),
                        "trust": line.trust.map { ink.badge($0.text, $0.tint, .subtle) } ?? .null]
            }
        }
        return [("rows", .list(list)), ("order", .list(order)), ("countText", .string("\(order.count) items"))]
    }

    func documentValues(dark: Bool) -> [(String, Value)] {
        let ink = CodeEditorInk(isDark: dark)
        var detail = Value.null
        if let entry = selected?.entry {
            let page = DocDetail(entry)
            detail = ["title": .string(page.title), "kind": ink.badge(page.kind.text, page.kind.tint), "trust": page.trust.map { ink.badge($0.text, $0.tint, .subtle) } ?? .null,
                      "category": .string(page.category), "signature": .string(page.signature), "body": .string(page.body),
                      "parameters": page.parameters.map { ink.spans($0, size: 11) } ?? .null, "returns": page.returns.map { ink.spans($0, size: 11) } ?? .null,
                      "example": .string(page.example ?? ""), "snippet": .string(page.snippet ?? "")]
        }
        return [("plate", .string(CodeEditorInk.hex(EditorDesignPalette.sidebarBackground(dark: dark)))), ("query", .string(query)),
                ("filters", .list(Self.filterTabs.map { .string($0.0) })), ("filter", .int(filterTab ?? 0)), ("selected", .int(selectedRow)),
                ("detail", detail), ("insertTitle", .string(Self.insertTitle(missingImport: selected?.missingImport))), ("insertEnabled", .bool(selected != nil))]
    }

    enum Outcome: Equatable {
        case none, changed, close
        case insert(LoomDocEntry, missingImport: String?)
    }

    mutating func handle(_ event: String, _ args: [Value], sourcePending: Bool = false) -> Outcome {
        switch (event, args.first) {
        case let ("query", .string(text)?):
            query = text
            reload(searchChanged: true, sourcePending: sourcePending, previousEntry: selected?.entry)
        case let ("filter", tab?):
            guard let tab = tab.asInt, selectFilter(tab: tab) else { return .none }
            reload(searchChanged: false, sourcePending: sourcePending, previousEntry: selected?.entry)
        case let ("select", row?):
            guard let row = row.asInt, select(row: row) else { return .none }
        case ("insert", _):
            guard let requested = selected?.entry, let chosen = insertion(requested: requested, selectedRow: selectedRow) else { return .none }
            return .insert(chosen.entry, missingImport: chosen.missingImport)
        case ("close", _): return .close
        default: return .none
        }
        return .changed
    }
}
