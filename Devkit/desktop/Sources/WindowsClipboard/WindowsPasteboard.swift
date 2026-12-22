#if LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices

final class WindowsPasteboard: PlatformPasteboard {
    typealias Kind = PlatformPasteboardType
    private let board: Clipboard
    private let lock = NSLock()
    private var declared: [Kind] = []
    private var revision: Int?
    private static let supported: [Kind] = [.fileURL, .fileNames, .png, .url, .string]

    init(_ board: Clipboard) { self.board = board }

    var changeCount: Int { board.changeCount }
    var hasString: Bool { string(forType: .string) != nil }
    var canReadImage: Bool { false }
    var filePaths: [String]? { board.paths }

    private func read<T>(_ kinds: [Kind] = supported, _ body: (Offer) -> T?) -> T? {
        board.snapshot { load in
            var offer = Offer()
            if kinds.contains(.fileURL) || kinds.contains(.fileNames) { offer.paths = load(.files).flatMap(WindowsFormat.paths) }
            if kinds.contains(.url) || kinds.contains(.string) {
                offer.text = load(.text).flatMap(WindowsFormat.string)?.replacingOccurrences(of: "\r\n", with: "\n")
                offer.link = load(.url).flatMap(WindowsFormat.string).flatMap(WindowsFormat.url)
            }
            if kinds.contains(.png) { offer.hasPNG = load(.png) != nil }
            return body(offer)
        }
    }

    private struct Offer {
        var text: String?
        var link: String?
        var paths: [String]?
        var hasPNG = false

        func has(_ kind: Kind) -> Bool {
            switch kind {
            case .fileURL, .fileNames: return paths != nil
            case .string: return text != nil || link != nil
            case .url: return link != nil || text.flatMap(WindowsFormat.url) != nil
            case .png: return hasPNG
            default: return false
            }
        }
    }

    func availableType(from types: [Kind]) -> Kind? { read(types) { offer in types.first(where: offer.has) } }

    var types: [Kind] {
        lock.withLock {
            read { offer in
                let all = revision == changeCount ? declared : []
                return all + Self.supported.filter { !all.contains($0) && offer.has($0) }
            } ?? []
        }
    }

    var pasteboardItems: [PlatformPasteboardItem] {
        read { offer in
            let types = Self.supported.filter(offer.has)
            if let paths = offer.paths {
                return paths.map { PlatformPasteboardItem(types: types, fileURL: WindowsFormat.fileURL($0)) }
            }
            return types.isEmpty ? [] : [PlatformPasteboardItem(types: types, fileURL: nil)]
        } ?? []
    }

    func string(forType type: Kind) -> String? {
        read([type]) { offer in
            switch type {
            case .string: return offer.text ?? offer.link
            case .url: return offer.link ?? offer.text.flatMap(WindowsFormat.url)
            case .fileURL: return offer.paths?.first.flatMap(WindowsFormat.fileURL)?.absoluteString
            default: return nil
            }
        }
    }

    func data(forType type: Kind) -> Data? {
        if type == .png { return board.png }
        if type == .fileNames, let filePaths {
            return try? PropertyListSerialization.data(fromPropertyList: filePaths, format: .binary, options: 0)
        }
        return string(forType: type).map { Data($0.utf8) }
    }

    func clearContents() -> Int { declareTypes([]) }

    func declareTypes(_ types: [Kind]) -> Int {
        lock.withLock {
            if let next = board.publish([:]) {
                revision = next
                declared = types.filter(Self.supported.contains)
            }
            return changeCount
        }
    }

    func addTypes(_ types: [Kind]) -> Int {
        lock.withLock {
            guard revision == changeCount else { return changeCount }
            for kind in types where Self.supported.contains(kind) && !declared.contains(kind) { declared.append(kind) }
            return changeCount
        }
    }

    private func set(_ kind: Format, _ bytes: [UInt8]?) -> Bool {
        lock.withLock {
            guard let next = board.update(kind, bytes: bytes, revision: revision) else { return false }
            revision = next
            return true
        }
    }

    func setString(_ string: String, forType type: Kind) -> Bool {
        switch type {
        case .string:
            guard let bytes = WindowsFormat.text(string) else { return false }
            return set(.text, bytes)
        case .url:
            guard let url = WindowsFormat.url(string), let bytes = WindowsFormat.wide(url, limit: Format.url.limit) else { return false }
            return set(.url, bytes)
        case .fileURL:
            guard let url = URL(string: string), let path = WindowsFormat.path(url), let bytes = WindowsFormat.drop([path]) else { return false }
            return set(.files, bytes)
        default: return false
        }
    }

    func setData(_ data: Data?, forType type: Kind) -> Bool {
        if type == .png {
            guard let data else { return set(.png, nil) }
            guard !data.isEmpty, data.count <= Format.png.limit else { return false }
            return set(.png, Array(data))
        }
        guard let data, data.count <= Format.text.limit * 2, let value = String(data: data, encoding: .utf8) else { return false }
        return setString(value, forType: type)
    }

    func copyText(_ text: String) -> Bool {
        guard let bytes = WindowsFormat.text(text) else { return false }
        return replace(.text, bytes)
    }

    func writeFileURLs(_ urls: [URL]) -> Bool {
        guard (1...4096).contains(urls.count) else { return false }
        let paths = urls.compactMap(WindowsFormat.path)
        guard paths.count == urls.count, let bytes = WindowsFormat.drop(paths) else { return false }
        return replace(.files, bytes)
    }

    private func replace(_ kind: Format, _ bytes: [UInt8]) -> Bool {
        lock.withLock {
            guard let next = board.publish([kind: bytes]) else { return false }
            revision = next
            declared = []
            return true
        }
    }

    func write<Image>(fileURLs: [URL], images: [Image]) -> Bool {
        images.isEmpty && writeFileURLs(fileURLs)
    }
}
#endif
