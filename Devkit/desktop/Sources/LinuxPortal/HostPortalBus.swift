import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices

public final class HostPortalBus: PortalBus, PortalWorkspaceBus {
    private static let lock = NSLock()
    private static var connected: HostPortalBus?

    private let lock = NSLock()
    private let sending = NSLock()
    private var name = ""
    private var lastID: UInt32 = 0
    private var replies: [UInt32: (String?) -> Void] = [:]
    private var responses: [UInt32: (handle: String, handler: (PortalFileChooserResponse) -> Void)] = [:]
    private var losses: [UInt32: () -> Void] = [:]
    private var uris: [String] = []
    private var isConnected = false

    private init() {}

    public static func connect() -> HostPortalBus? {
        lock.withLock {
            if let connected { return connected.lock.withLock({ connected.isConnected }) ? connected : nil }
            let bus = HostPortalBus()
            connected = bus
            guard loom_portal_connect({ kind, id, code, text in
                HostPortalBus.connected?.receive(kind, id: id, code: code, text: String(cString: text))
            }) else {
                connected = nil
                return nil
            }
            return bus
        }
    }

    public var uniqueName: String { lock.withLock { name } }
    public var observationCount: Int { lock.withLock { responses.count + losses.count } }

    public func onResponse(handle: String, _ handler: @escaping (PortalFileChooserResponse) -> Void) -> PlatformObservation {
        let id = lock.withLock {
            let id = nextID()
            responses[id] = (handle, handler)
            return id
        }
        return PlatformBlockObservation { [weak self] in self?.remove(id) }
    }

    public func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation {
        let (id, isConnected) = lock.withLock {
            let id = nextID()
            if self.isConnected { losses[id] = handler }
            return (id, self.isConnected)
        }
        if !isConnected { handler() }
        return PlatformBlockObservation { [weak self] in self?.remove(id) }
    }

    public func send(_ request: PortalFileChooserRequest, reply: @escaping (String?) -> Void) {
        let id = lock.withLock { () -> UInt32? in
            guard isConnected else { return nil }
            let id = nextID()
            replies[id] = reply
            return id
        }
        guard let id else { return reply(nil) }
        sending.withLock {
            for (name, option) in request.options {
                switch option {
                case let .string(text): loom_portal_text(name, text)
                case let .flag(on): loom_portal_flag(name, on)
                case let .path(bytes): loom_portal_path(name, String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
                case let .filters(filters): filters.forEach(add)
                }
            }
            loom_portal_send(id, request.method.rawValue, request.parent, request.title)
        }
    }

    public func close(handle: String) { loom_portal_close(handle) }

    public func openURI(_ uri: String) -> Bool { loom_portal_open_uri(uri) }
    public func openFile(_ path: String) -> Bool { loom_portal_open_file(path, false) }
    public func openDirectory(containing path: String) { _ = loom_portal_open_file(path, true) }
    public func showItems(_ uris: [String]) -> Bool { loom_portal_show_items(uris.joined(separator: "\n")) }

    private func add(_ filter: PortalFileFilter) {
        loom_portal_filter(filter.name)
        for rule in filter.rules {
            switch rule {
            case let .glob(pattern): loom_portal_rule(0, pattern)
            case let .mimeType(type): loom_portal_rule(1, type)
            }
        }
    }

    private func nextID() -> UInt32 {
        lastID &+= 1
        return lastID
    }

    private func remove(_ id: UInt32) {
        lock.withLock {
            responses[id] = nil
            losses[id] = nil
        }
    }

    private func receive(_ kind: UInt32, id: UInt32, code: UInt32, text: String) {
        switch kind {
        case 0:
            lock.withLock {
                name = text
                isConnected = true
            }
        case 1:
            lock.withLock { replies.removeValue(forKey: id) }?(code == 1 ? text : nil)
        case 2:
            lock.withLock { uris.append(text) }
        case 3:
            let (uris, handlers) = lock.withLock {
                defer { self.uris = [] }
                return (self.uris, responses.values.filter { $0.handle == text }.map(\.handler))
            }
            handlers.forEach { $0(PortalFileChooserResponse(code: code, uris: uris)) }
        default:
            let (handlers, unanswered) = lock.withLock {
                guard id == 1 else { return (Array(losses.values), [(String?) -> Void]()) }
                defer { replies = [:] }
                isConnected = false
                return (Array(losses.values), Array(replies.values))
            }
            unanswered.forEach { $0(nil) }
            handlers.forEach { $0() }
        }
    }
}
