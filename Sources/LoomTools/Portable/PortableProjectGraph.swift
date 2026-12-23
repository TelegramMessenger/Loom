import Foundation
import LoomCompiler
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI

public struct LoomProjectGraph {
    private static func withPool<T>(_ body: () throws -> T) rethrows -> T {
        #if canImport(ObjectiveC)
        return try autoreleasepool(invoking: body)
        #else
        return try body()
        #endif
    }

    public static func edges(_ document: Document, contracts: Set<String>) -> [String: [String]] {
        let components = Set((document.symbols?.calls ?? []).filter { $0.kind == .component }.map(\.name))
        let functions = document.functions
        var reads = Set<String>(), actions = Set<String>(), writes = Set<String>()
        for binding in document.sources where functions.indices.contains(Int(binding.function)) {
            reads.insert(functions[Int(binding.function)])
        }
        func action(_ index: Int32) {
            if functions.indices.contains(Int(index)) { actions.insert(functions[Int(index)]) }
        }
        func walk(_ ops: [ActionOp]) {
            for op in ops {
                switch op {
                case let .set(slot, _), let .append(slot, _), let .remove(slot, _), let .toggle(slot),
                     let .setField(slot, _, _, _), let .setIndex(slot, _, _):
                    if document.state.indices.contains(Int(slot)) { writes.insert(document.state[Int(slot)].name) }
                case let .host(index, _), let .awaitHost(index, _, _, _, _, _, _): action(index)
                case let .awaitGroup(_, branches, _, _, _, _, _): branches.forEach { action($0.function) }
                case let .animate(_, body), let .timer(_, _, _, _, body): walk(body)
                case let .ifElse(_, yes, no): walk(yes); walk(no)
                default: break
                }
            }
        }
        for item in document.actions { walk(item.ops) }
        let libraries = Set(functions.compactMap { $0.split(separator: ".").first.map(String.init) })
        return ["components": components.sorted(), "contracts": components.intersection(contracts).sorted(),
                "sources": reads.sorted(), "actions": actions.sorted(), "writes": writes.sorted(),
                "state": document.state.map(\.name).sorted(), "libraries": libraries.sorted(),
                "functions": Set(functions).sorted(), "handlers": document.handlers.map(\.name).sorted()]
    }

    public static func slice(_ query: String, screens: [String], contracts: Set<String>, offset: Int, limit: Int, batch: Int,
                             compile: (String) throws -> Document) throws -> [String: Any] {
        guard !query.isEmpty, (0...1000000).contains(offset), (1...1000000).contains(limit) else {
            throw LoomToolError("Expected a graph query, a positive limit and a nonnegative offset")
        }
        let fields = ["components", "contracts", "sources", "actions", "functions", "libraries"]
        if screens.contains(query) {
            let document = try compile(query)
            let graph = edges(document, contracts: contracts)
            var response: [String: Any] = ["screen": query, "symbols": document.symbols?.calls.isEmpty == false]
            for (name, values) in graph { response[name] = Array(values.dropFirst(offset).prefix(limit)) }
            if graph.values.contains(where: { $0.count > offset + limit }) { response["next"] = offset + limit }
            return response
        }
        let ordered = screens.sorted()
        var matches = [[String: Any]](), failed = [String](), index = offset
        for id in ordered.dropFirst(offset).prefix(batch) {
            index += 1
            do {
                let graph = try withPool { edges(try compile(id), contracts: contracts) }
                let uses = fields.filter { graph[$0]?.contains(query) == true }
                if !uses.isEmpty { matches.append(["screen": id, "edges": uses]) }
                if matches.count == limit { break }
            } catch { failed.append(id) }
        }
        var result: [String: Any] = ["query": query, "users": matches, "scanned": index - offset]
        if !failed.isEmpty { result["unavailable"] = Array(failed.prefix(10)); result["errors"] = failed.count }
        if index < ordered.count { result["next"] = index }
        return result
    }

    public static func graph(
        _ query: String,
        root: URL,
        profile: LoomHostProfile = .current,
        libraries: [LoomLibrary] = [],
        registry providedRegistry: LoomLibraries? = nil,
        trust: LoomTrust = .app,
        theme: LoomThemeVocabulary? = nil,
        limit: Int = 80,
        offset: Int = 0
    ) throws -> [String: Any] {
        let files = LoomPortableCheck.repositoryScreens(root: root)
        let baseRegistry = providedRegistry ?? LoomPortableCheck.buildRegistry(profile: profile, libraries: libraries)
        var preparedPrelude: Result<LoomCompiler.PreparedPrelude, Error>?
        func prelude() throws -> LoomCompiler.PreparedPrelude {
            if let preparedPrelude { return try preparedPrelude.get() }
            let built = Result { try LoomCompiler.PreparedPrelude(profile.prelude ?? "") }
            preparedPrelude = built
            return try built.get()
        }
        return try slice(query, screens: Array(files.keys), contracts: profile.contractNames,
                         offset: offset, limit: min(200, limit), batch: files.count) { id in
            guard let file = files[id] else { throw LoomToolError("Missing screen " + id) }
            let registry = try LoomPortableCheck.fixtureRegistry(for: file, base: baseRegistry)
            return try LoomPortableCheck.compileScreen(file, prelude: try prelude(), registry: registry, trust: trust, theme: theme)
        }
    }
}
