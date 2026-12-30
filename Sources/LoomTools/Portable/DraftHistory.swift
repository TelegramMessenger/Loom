import Foundation
@_spi(LoomTools) import LoomUI

public final class LoomDraftHistory {
    private let owner = UUID().uuidString

    public init() {}

    deinit { _ = try? LoomChangedScreens.ask("draft forget", ["owner": owner]) }

    private func ask(_ name: String, _ url: URL, _ original: Data?, _ fields: [String: Any?] = [:], body: Data = Data()) throws -> LoomChangedScreens {
        let draft: [String: Any?] = ["owner": owner, "file": url.path, "id": url.deletingPathExtension().lastPathComponent, "now": Date().timeIntervalSince1970,
                                     "original": original.map { String(decoding: $0, as: UTF8.self) }]
        do { return try LoomChangedScreens.ask(name, draft.merging(fields) { $1 }, body: body) } catch let e as LoomOverrideError { throw LoomToolError(e.description) }
    }

    public func remove(_ url: URL) { _ = try? ask("draft forget", url, nil) }

    public func report(_ url: URL, original: Data) -> [String: Any] { (try? ask("draft", url, original))?["report"] ?? [:] }

    public func restore(_ url: URL, original: Data, method: String, params: [String: String], probe: (String, String) -> Void = { _, _ in }) throws -> Data? {
        let next = try ask("draft move", url, original, ["method": method, "params": params])
        guard next.fields["moved"] != nil else { return nil }
        if let title = next.fields["title"] as? String, let request = next.fields["request"] as? String,
           let kind = ["skin_override": "component", "skin_add_screen": "screen"][request] { probe(kind, title) }
        return next.body
    }

    public func save(_ url: URL, original: Data?, candidate: Data, method: String, params: [String: String], write: () throws -> Void) throws -> [String: Any] {
        let source = Data(String(decoding: candidate, as: UTF8.self).utf8), fields: [String: Any?] = ["method": method, "params": params]
        _ = try ask("draft check", url, original, fields, body: source)
        try write()
        return try ask("draft save", url, original, fields, body: source)["cursor"] ?? [:]
    }
}
