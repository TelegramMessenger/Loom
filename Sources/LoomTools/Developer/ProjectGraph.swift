import Foundation
import LoomCore

extension LoomDeveloperTools {
    func graph(_ query: String, limit: Int, offset: Int) throws -> [String: Any] {
        guard let root else { throw LoomToolError("A project root is required") }
        let files = LoomDirectoryHost.repositoryScreens(root: root)
        return try LoomProjectGraph.slice(query, screens: Array(files.keys), contracts: profile.contractNames,
                                          offset: offset, limit: min(200, limit), batch: files.count) { id in
            guard let file = files[id] else { throw LoomToolError("Missing screen " + id) }
            return try compile(file)
        }
    }
}
