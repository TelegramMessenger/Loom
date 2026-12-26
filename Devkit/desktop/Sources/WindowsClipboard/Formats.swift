import Foundation

extension Clipboard {
    func copy(_ text: String) -> Bool {
        let limit = Format.text.limit
        guard text.utf8.count <= limit * 2, !text.utf8.contains(0) else { return false }
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n", options: .literal)
            .replacingOccurrences(of: "\n", with: "\r\n")
        guard normalized.utf16.count < limit / 2,
              let bytes = normalized.data(using: .utf16LittleEndian) else { return false }
        return publish([(.text, Array(bytes) + [0, 0])])
    }
}
