import Foundation
import LoomCompiler
import LoomCore
import LoomUI

extension LoomCompilation {
    private static let editorPreludeCache = LoomCompiler.PreludeCache()

    public static func inProcess(_ source: String, prelude: String?, libraries: LoomLibraries?, trust: LoomTrust, modules: LoomModuleResolver? = nil, sourceID: String? = nil) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) {
        try inProcess(source, prelude: prelude, libraries: libraries, trust: trust, modules: modules, sourceID: sourceID, moduleParseCache: nil)
    }

    private static func inProcess(_ source: String, prelude: String?, libraries: LoomLibraries?, trust: LoomTrust, modules: LoomModuleResolver?, sourceID: String?, moduleParseCache: ModuleParseCache?) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) {
        do {
            var warnings: [Failure] = []
            let (document, map) = try LoomCompiler.compileWithSourceMap(source, prelude: prelude, preludeCache: editorPreludeCache, libraries: libraries, trust: trust, modules: modules, sourceID: sourceID, moduleParseCache: moduleParseCache, warnings: { warnings.append(Failure(message: $0.message, line: $0.line, column: $0.column)) })
            lastWarnings = warnings
            #if !LOOM_PORTABLE
            if trust == .app, let e = LoomShaders.compileError(document) { throw Failure(message: e.message, line: e.line, column: e.column) }
            #endif
            var checked = try Document(data: document.encoded())
            checked.symbols = document.symbols
            return (checked, map)
        } catch let e as CompileError {
            if let file = e.file, file != sourceID {
                throw Failure(message: "\(file):\(e)")
            }
            throw Failure(message: e.message, line: e.line, column: e.column)
        }
    }

    public static func useInProcessCompiler() {
        compile = { try inProcess($0, prelude: $1, libraries: $2, trust: $3) }
        let moduleParseCache = ModuleParseCache()
        compileWithModules = { try inProcess($0, prelude: $1, libraries: $2, trust: $3, modules: $4, sourceID: $5, moduleParseCache: moduleParseCache) }
    }
}
