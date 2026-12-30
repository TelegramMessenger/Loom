import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices

final class HostSearchBus: GnomeSearchBus {
    private static let connections = DispatchQueue(label: "loom.search")
    private static let lock = NSLock()
    private static var token: UInt64 = 0
    private static var handler: ((GnomeSearchCall) -> Void)?

    private let name: String
    private let path: String

    private init(name: String, path: String) {
        self.name = name
        self.path = path
    }

    static func install(_ endpoint: (busName: String, objectPath: String)?) -> GnomeSearchProvider? {
        lock.withLock { disconnect() }
        guard let endpoint, endpoint.busName != "org.gnome.Shell",
              !endpoint.busName.utf8.contains(0), !endpoint.objectPath.utf8.contains(0) else { return nil }
        return GnomeSearchProvider(bus: HostSearchBus(name: endpoint.busName, path: endpoint.objectPath))
    }

    func observe(_ handler: @escaping (GnomeSearchCall) -> Void) -> PlatformObservation {
        let token = Self.lock.withLock {
            Self.token += 1
            let token = Self.token
            Self.handler = handler
            Self.connections.async { [name, path] in
                loom_search_connect(name, path, token) { token, kind, ids, terms in
                    HostSearchBus.receive(token, kind, ids.words, terms.words)
                }
            }
            return token
        }
        return PlatformBlockObservation {
            Self.lock.withLock {
                if Self.token == token { Self.disconnect() }
            }
        }
    }

    private static func disconnect() {
        guard handler != nil else { return }
        handler = nil
        connections.async { loom_search_disconnect() }
    }

    private static func receive(_ token: UInt64, _ kind: UInt32, _ ids: [String], _ terms: [String]) {
        func deliver(_ call: GnomeSearchCall) {
            let callback = lock.withLock { token == self.token ? handler : nil }
            callback?(call)
        }
        switch kind {
        case 0: deliver(.initialResultSet(terms: terms, reply: { reply($0.lazy.map { ($0, nil) }) }))
        case 1: deliver(.subsearchResultSet(previous: ids, terms: terms, reply: { reply($0.lazy.map { ($0, nil) }) }))
        case 2: deliver(.resultMetas(ids: ids, reply: { reply($0.lazy.map { ($0.id, $0) }) }))
        case 3:
            guard let id = ids.first else { return }
            HostMainQueue.async { deliver(.activateResult(id: id, terms: terms)) }
        case 4: HostMainQueue.async { deliver(.launchSearch(terms: terms)) }
        default: break
        }
    }

    private static func reply(_ values: some Sequence<(String, GnomeSearchMeta?)>) {
        var storage = [NSData]()
        func borrow(_ data: NSData) -> LoomSearchBytes { storage.append(data); return loom_search_bytes(data.bytes, data.length) }
        let empty = loom_search_bytes(nil, 0)
        let rows = values.prefix(100).map { id, meta in
            let icon = meta?.icon.flatMap { $0.pixels.count <= 64 * 64 * 4 ? $0 : nil }
            return LoomSearchRow(id: borrow(Data(id.utf8.prefix(1025)) as NSData),
                                 name: meta.map { borrow(Data(String($0.name.unicodeScalars.prefix(4096)).utf8) as NSData) } ?? empty,
                                 detail: meta.map { borrow(Data(String($0.description.unicodeScalars.prefix(4096)).utf8) as NSData) } ?? empty,
                                 pixels: icon.map { borrow($0.pixels as NSData) } ?? empty, width: icon?.width ?? 0, height: icon?.height ?? 0,
                                 stride: icon?.rowStride ?? 0, bits: icon?.bitsPerSample ?? 0, channels: icon?.channels ?? 0,
                                 alpha: icon?.hasAlpha ?? false, hasIcon: icon != nil)
        }
        withExtendedLifetime(storage) { loom_search_send(rows, rows.count) }
    }
}

private extension LoomSearchBytes {
    var words: [String] {
        Data(bytes: data, count: length).split(separator: 0, omittingEmptySubsequences: false).dropLast().map { String(decoding: $0, as: UTF8.self) }
    }
}
