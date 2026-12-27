import Foundation
import LoomCompiler

struct LibraryBrowserState {
    enum Row: Equatable {
        case header(title: String, count: Int, imported: Bool, libraryName: String?)
        case entry(LoomDocEntry, libraryName: String?, imported: Bool)

        var isHeader: Bool { if case .header = self { true } else { false } }

        var badge: DocDetail.Badge? {
            guard case .header(_, _, true, _?) = self else { return nil }
            return DocDetail.Badge(text: "imported", tint: .green)
        }
    }

    var source = ""
    var data = LoomCompletionData()
    private var search = LoomBrowserSearch()
    var query = ""
    var filter: LoomBrowserFilter = .all
    private(set) var rows: [Row] = [] { didSet { revision += 1 } }
    private(set) var revision = 0
    private(set) var selectedRow = -1

    static let filterTabs: [(String, LoomBrowserFilter)] = [
        ("All", .all),
        ("Libs", .libraries),
        ("Prelude", .prelude),
        ("Stdlib", .stdlib),
        ("Views", .views),
        ("Mods", .modifiers),
    ]

    var filterTab: Int? { Self.filterTabs.firstIndex { $0.1 == filter } }

    mutating func selectFilter(tab: Int) -> Bool {
        guard Self.filterTabs.indices.contains(tab) else { return false }
        filter = Self.filterTabs[tab].1
        return true
    }

    mutating func clearSearch() -> Bool {
        guard !query.isEmpty || filter != .all else { return false }
        (query, filter) = ("", .all)
        return true
    }

    static func insertTitle(missingImport library: String?) -> String {
        library.map { "Insert + import \($0)" } ?? "Insert"
    }

    @discardableResult
    mutating func reload(searchChanged: Bool, sourcePending: Bool, previousEntry: LoomDocEntry?) -> Bool {
        let canReuseRows = searchChanged && !sourcePending && data.moduleResolver == nil
        var current = search
        let sections = LoomCompletion.browserSections(source: source, data: data, query: query, filter: filter, search: &current)
        search = current
        var built: [Row] = []
        for sec in sections {
            built.append(.header(title: sec.title, count: sec.items.count, imported: sec.imported, libraryName: sec.libraryName))
            built += sec.items.map { .entry($0, libraryName: sec.libraryName, imported: sec.imported) }
        }
        let changed = !canReuseRows || rows != built
        if changed { rows = built }
        let kept = previousEntry.flatMap { findRow(named: $0.qualifiedName, kind: $0.kind) }
        selectedRow = kept ?? rows.firstIndex { !$0.isHeader } ?? -1
        return changed
    }

    mutating func select(row: Int) -> Bool {
        guard row >= 0, row < rows.count, !rows[row].isHeader else { return false }
        selectedRow = row
        return true
    }

    var selected: (entry: LoomDocEntry, missingImport: String?)? { selection(at: selectedRow) }

    func findRow(named name: String, kind: LoomDocEntry.Kind? = nil) -> Int? {
        rows.firstIndex { row in
            guard case let .entry(entry, _, _) = row, kind == nil || entry.kind == kind else { return false }
            return entry.qualifiedName == name || entry.name == name || ".\(entry.name)" == name
        }
    }

    var visibleEntryNames: [String] {
        rows.compactMap { if case let .entry(entry, _, _) = $0 { entry.qualifiedName } else { nil } }
    }

    func selection(at row: Int) -> (entry: LoomDocEntry, missingImport: String?)? {
        guard row >= 0 && row < rows.count, case let .entry(entry, libName, imported) = rows[row] else { return nil }
        return (entry, imported ? nil : libName)
    }

    func insertion(requested: LoomDocEntry, selectedRow: Int) -> (entry: LoomDocEntry, missingImport: String?)? {
        guard let selected = selection(at: selectedRow),
              requested.qualifiedName == selected.entry.qualifiedName, requested.kind == selected.entry.kind else { return nil }
        return selected
    }

    static func snippet(for entry: LoomDocEntry, in source: String, at location: Int) -> String {
        let text = entry.insertTemplate ?? entry.qualifiedName
        let followsDot = location > 0 && (source as NSString).character(at: location - 1) == 46
        return entry.kind == .modifier && !followsDot ? "." + text : text
    }
}
