import Foundation
@testable import LoomUI

extension LoomOverrideRecord {
    var base: [String: Any]? { json["base"] as? [String: Any] }
    var baseSource: String? { json["baseSource"] as? String }
    var attempts: Int? { json["attempts"] as? Int }
}

extension LoomScreenResolver {
    func recordURL(id: String) -> URL { directory!.appendingPathComponent(id + ".loom.record") }

    func editRecord(id: String, _ fields: [String: Any]) throws {
        let url = recordURL(id: id)
        let record = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
        let data = try JSONSerialization.data(withJSONObject: record.merging(fields) { $1 }, options: [.sortedKeys])
        try data.write(to: url)
        if let signature = signer?.signature(fileName: url.lastPathComponent, data: data) {
            try LoomOverrideSigner.encode(signature).write(to: LoomScreenResolver.signatureURL(url))
        }
    }
}
