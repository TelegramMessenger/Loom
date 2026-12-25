import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices

public final class HostNotificationBus: DesktopNotificationBus {
    private static let lock = NSLock()
    private static var connected: HostNotificationBus?

    private let lock = NSLock()
    private let sending = NSLock()
    private let tones = NotificationTones()
    private var lastID: UInt32 = 0
    private var names: [String] = []
    private var questions: [UInt32: ([String]?) -> Void] = [:]
    private var inhibitions: [UInt32: (Bool?) -> Void] = [:]
    private var replies: [UInt32: (UInt32?) -> Void] = [:]
    private var handlers: [UInt32: (DesktopNotificationSignal) -> Void] = [:]

    private init() {}

    public static func connect() -> HostNotificationBus? {
        lock.withLock {
            if let connected { return connected }
            let bus = HostNotificationBus()
            connected = bus
            guard loom_notifications_connect({ kind, id, code, text in
                HostNotificationBus.connected?.receive(kind, id: id, code: code, text: String(cString: text))
            }) else {
                connected = nil
                return nil
            }
            return bus
        }
    }

    public func observe(_ handler: @escaping (DesktopNotificationSignal) -> Void) -> PlatformObservation {
        let id = lock.withLock {
            let id = nextID()
            handlers[id] = handler
            return id
        }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.handlers[id] = nil } }
    }

    public func capabilities(_ reply: @escaping ([String]?) -> Void) {
        let id = lock.withLock {
            let id = nextID()
            questions[id] = reply
            return id
        }
        if !loom_notifications_capabilities(id) { lock.withLock { questions.removeValue(forKey: id) }?(nil) }
    }

    public func isInhibited(_ reply: @escaping (Bool?) -> Void) {
        let id = lock.withLock {
            let id = nextID()
            inhibitions[id] = reply
            return id
        }
        if !loom_notifications_inhibited(id) { lock.withLock { inhibitions.removeValue(forKey: id) }?(nil) }
    }

    public func notify(_ call: DesktopNotificationCall, replaces: UInt32, reply: @escaping (UInt32?) -> Void) {
        let id = lock.withLock {
            let id = nextID()
            replies[id] = reply
            return id
        }
        let sent = sending.withLock {
            for index in stride(from: 0, to: call.actions.count - 1, by: 2) { loom_notifications_action(call.actions[index], call.actions[index + 1]) }
            for (name, hint) in call.hints {
                switch hint {
                case let .string(path) where name == "sound-file":
                    if let file = tones.playableFile(path) { loom_notifications_text(name, file) } else { loom_notifications_text("sound-name", "message-new-instant") }
                case let .string(text): loom_notifications_text(name, text)
                case let .flag(on): loom_notifications_flag(name, on)
                }
            }
            loom_notifications_text("desktop-entry", HostLauncher.applicationID())
            return loom_notifications_send(id, replaces, call.summary, call.body)
        }
        if !sent { lock.withLock { replies.removeValue(forKey: id) }?(nil) }
    }

    public func close(id: UInt32) { loom_notifications_close(id) }

    private func nextID() -> UInt32 {
        lastID &+= 1
        return lastID
    }

    private func send(_ signal: DesktopNotificationSignal) {
        lock.withLock { Array(handlers.values) }.forEach { $0(signal) }
    }

    private func receive(_ kind: UInt32, id: UInt32, code: UInt32, text: String) {
        switch kind {
        case 1:
            lock.withLock { names.append(text) }
        case 2:
            let (names, reply) = lock.withLock {
                defer { self.names = [] }
                return (self.names, questions.removeValue(forKey: id))
            }
            reply?(code == 1 ? names : nil)
        case 3:
            lock.withLock { replies.removeValue(forKey: id) }?(code == 0 ? nil : code)
        case 4:
            send(.closed(id))
        case 5:
            send(.invoked(id, action: text))
        case 6:
            send(.replied(id, text: text))
        case 7:
            send(.serverChanged)
        case 9:
            lock.withLock { inhibitions.removeValue(forKey: id) }?(code == 0 ? nil : code == 2)
        default:
            let (questions, inhibitions, replies) = lock.withLock {
                defer {
                    self.questions = [:]
                    self.inhibitions = [:]
                    self.replies = [:]
                }
                return (Array(self.questions.values), Array(self.inhibitions.values), Array(self.replies.values))
            }
            questions.forEach { $0(nil) }
            inhibitions.forEach { $0(nil) }
            replies.forEach { $0(nil) }
            send(.serverChanged)
        }
    }
}
