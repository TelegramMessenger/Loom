import Foundation
import LoomCompiler
import LoomCore
@_spi(LoomTools) import LoomUI

public class LoomEditingDirectoryHost: LoomReadingDirectoryHost, LoomEditingHost {
    public func writeDraft(id: String, source: String) -> Bool { false }

    func shownSource(of id: String) -> String {
        id == LoomOverrideHistory.componentsID ? components() : source(of: id) ?? ""
    }

    private func change<T>(_ body: () throws -> T) throws -> T {
        do { return try body() } catch let e as LoomOverrideError { throw LoomToolError(e.description) }
    }

    public func writeScreen(id: String, source: String) throws {
        try writeScreen(id: id, source: source, request: "")
    }

    public func writeScreen(id: String, source: String, request: String) throws {
        guard LoomScreenResolver.isValidScreenId(id) else { throw LoomToolError("bad screen id") }
        let base = bundledSource(of: id)
        if resolver.tracksVersions && base == nil { throw LoomToolError("no baseline source for \(id)") }
        try change { try resolver.write(id: id, source: source, request: request, before: shownSource(of: id), baseSource: base) }
    }

    public func revertScreen(id: String) throws {
        guard LoomScreenResolver.isValidScreenId(id) else { throw LoomToolError("bad screen id") }
        if (try? moveHistory(id: id, .goto(0))) != nil { return }
        try resolver.removeOverride(id: id)
    }

    public func writeComponents(_ source: String) throws {
        try change { try resolver.writeComponents(source) }
    }

    public func revertComponents() throws {
        if (try? moveHistory(id: LoomOverrideHistory.componentsID, .goto(0))) != nil { return }
        try change { try resolver.removeComponents() }
    }

    public func writeComponents(_ source: String, request: String) throws {
        try change { try resolver.writeComponents(source, request: request, before: components()) }
    }

    public func history(id: String) throws -> LoomOverrideHistory {
        guard LoomOverrideHistory.isValidID(id) else { throw LoomToolError("bad screen id") }
        return try change { try resolver.history(id: id) }
    }

    public func moveHistory(id: String, _ move: LoomOverrideHistory.Move) throws -> (history: LoomOverrideHistory, diff: String) {
        guard LoomOverrideHistory.isValidID(id) else { throw LoomToolError("bad screen id") }
        let isComponents = id == LoomOverrideHistory.componentsID
        if !isComponents, let problem = changeRefusal(id: id) { throw LoomToolError(problem) }
        let before = shownSource(of: id), bundled = isComponents ? nil : bundledDocument(of: id), module = !isComponents && resolver.isModule(id)
        let moved = try change {
            try resolver.move(id: id, move, baseSource: isComponents ? nil : bundledSource(of: id)) { candidate in
                if isComponents { return LoomEditingTools.componentsProblem(candidate, host: self) }
                if module { return resolver.validateModule(id: id, source: candidate) }
                return bundled.flatMap { resolver.validate(id: id, source: candidate, bundled: $0) }
            }
        }
        return (moved, LoomPortableAST.shortDiff(from: before, to: shownSource(of: id), name: id))
    }
}
