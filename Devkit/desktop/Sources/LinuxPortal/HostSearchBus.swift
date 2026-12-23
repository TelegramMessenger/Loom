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
        case 0: deliver(.initialResultSet(terms: terms, reply: results))
        case 1: deliver(.subsearchResultSet(previous: ids, terms: terms, reply: results))
        case 2: deliver(.resultMetas(ids: ids, reply: metas))
        case 3:
            guard let id = ids.first else { return }
            HostMainQueue.async { deliver(.activateResult(id: id, terms: terms)) }
        case 4: HostMainQueue.async { deliver(.launchSearch(terms: terms)) }
        default: break
        }
    }

    private static func validID(_ id: String) -> Bool {
        id.utf8.count <= 1024 && !id.utf8.contains(0)
    }

    private static func results(_ ids: [String]) {
        for id in ids.prefix(100) where validID(id) { loom_search_result(id) }
    }

    private static func metas(_ values: [GnomeSearchMeta]) {
        for meta in values.prefix(100) where validID(meta.id) {
            loom_search_meta(meta.id, String(meta.name.unicodeScalars.prefix(4096)), String(meta.description.unicodeScalars.prefix(4096)))
            if let icon = meta.icon, icon.pixels.count <= 64 * 64 * 4 {
                loom_search_pixels(icon.width, icon.height, icon.rowStride, icon.hasAlpha, icon.bitsPerSample, icon.channels, Array(icon.pixels), icon.pixels.count)
            }
        }
    }
}

private extension LoomSearchBytes {
    var words: [String] {
        Data(bytes: data, count: length).split(separator: 0, omittingEmptySubsequences: false).dropLast().map { String(decoding: $0, as: UTF8.self) }
    }
}
