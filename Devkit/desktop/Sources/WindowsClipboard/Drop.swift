import Foundation

extension WindowsFormat {
    static func validPath(_ path: String) -> Bool {
        guard path.utf16.count < 32768, !path.utf8.contains(where: { $0 < 32 || $0 == 47 }) else { return false }
        if path.utf8.starts(with: "\\\\".utf8) {
            let parts = path.utf8.dropFirst(2).split(separator: UInt8(ascii: "\\"), maxSplits: 2, omittingEmptySubsequences: false)
            return parts.count >= 2 && !parts[0].isEmpty && !parts[1].isEmpty
                && !parts[0].elementsEqual(".".utf8) && !parts[0].elementsEqual("?".utf8)
        }
        let prefix = Array(path.utf8.prefix(3))
        return prefix.count == 3 && (65...90).contains(prefix[0] & 0xdf) && prefix[1] == 58 && prefix[2] == 92
    }

    private static func hasDrivePrefix(_ path: Substring) -> Bool {
        guard let letter = path.utf8.first, (65...90).contains(letter & 0xdf) else { return false }
        return path.utf8.dropFirst().first == 58
    }

    private static func hasDriveRoot(_ path: Substring) -> Bool {
        guard hasDrivePrefix(path), let separator = path.utf8.dropFirst(2).first else { return false }
        return separator == 47 || separator == 92
    }

    static func path(_ url: URL) -> String? {
        guard url.isFileURL, url.query == nil, url.fragment == nil,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              !parts.percentEncodedPath.lowercased().contains("%2f"),
              !parts.percentEncodedPath.lowercased().contains("%5c") else { return nil }
        var path = parts.path
        if let host = parts.host, !host.isEmpty,
           !(host.lowercased() == "localhost" && hasDriveRoot(path.dropFirst())) {
            path = "//" + host + path
        } else if path.hasPrefix("/"), !path.hasPrefix("//") {
            path.removeFirst()
        }
        path = path.replacingOccurrences(of: "/", with: "\\", options: .literal)
        return validPath(path) ? path : nil
    }
}
