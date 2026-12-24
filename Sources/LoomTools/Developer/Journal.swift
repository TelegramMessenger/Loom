import Foundation
import LoomCore

extension LoomDeveloperTools {
    public func run(_ screen: URL, scenario name: String? = nil, writing output: URL? = nil) throws -> LoomJournal {
        guard LoomDiagnostics.isAvailable else { throw LoomToolError("journal requires a diagnostics build: a Debug build or one compiled with -DLOOM_DIAGNOSTICS") }
        let journal = LoomJournal()
        let profiler = LoomProfiler()
        profiler.onFault = { [weak journal] fault in
            journal?.diagnostics.record("error", fault.message, value: .string(fault.description))
        }
        func save() throws {
            if let output { try journal.write(to: output) }
        }
        do {
            let scenario = try LoomScenarioFile.load(beside: screen).resolve(name)
            let session = try makeSession(compile(screen), scenario: scenario, diagnostics: journal.diagnostics, recordCalls: false, profiler: profiler)
            try session.playScenario()
            session.view.runtime.profiler = nil
        } catch {
            journal.diagnostics.record("error", String(describing: error))
            try save()
            throw error
        }
        try save()
        return journal
    }
}
