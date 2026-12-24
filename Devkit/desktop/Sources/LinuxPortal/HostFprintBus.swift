import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices

final class HostFprintBus: FprintBus {
    private static let lock = NSLock()
    private static var connected: HostFprintBus?

    private let lock = NSLock()
    private var lastID: UInt32 = 0
    private var texts: [UInt32: [String]] = [:]
    private var replies: [UInt32: ([String]?) -> Void] = [:]
    private var lastSteps: [String: UInt32] = [:]
    private var statuses: [UInt32: (device: String, handler: (String, Bool) -> Void)] = [:]
    private var losses: [UInt32: () -> Void] = [:]

    private init() {}

    static func connect() -> HostFprintBus? {
        lock.withLock {
            if let connected { return connected }
            let bus = HostFprintBus()
            connected = bus
            guard loom_fprint_connect({ kind, id, code, text in
                HostFprintBus.connected?.receive(kind, id: id, code: code, text: String(cString: text))
            }) else {
                connected = nil
                return nil
            }
            return bus
        }
    }

    func defaultDevice(reply: @escaping (String?) -> Void) { call("GetDefaultDevice") { reply($0?.first) } }
    func enrolledFingers(device: String, reply: @escaping ([String]) -> Void) { call("ListEnrolledFingers", device) { reply($0 ?? []) } }
    func claim(device: String, reply: @escaping (Bool) -> Void) { call("Claim", device) { reply($0 != nil) } }
    func startVerification(device: String, reply: @escaping (Bool) -> Void) { call("VerifyStart", device) { reply($0 != nil) } }
    func stopVerification(device: String, reply: @escaping () -> Void) { call("VerifyStop", device) { _ in reply() } }
    func release(device: String, reply: @escaping () -> Void) { call("Release", device) { _ in reply() } }

    func onStatus(device: String, _ handler: @escaping (String, Bool) -> Void) -> PlatformObservation {
        let id = lock.withLock {
            let id = nextID()
            statuses[id] = (device, handler)
            return id
        }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.statuses[id] = nil } }
    }

    func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id = lock.withLock {
            let id = nextID()
            losses[id] = handler
            return id
        }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.losses[id] = nil } }
    }

    private func call(_ member: String, _ device: String = "", reply: @escaping ([String]?) -> Void) {
        let id = lock.withLock {
            let id = nextID()
            replies[id] = reply
            if member != "ListEnrolledFingers" { lastSteps[device] = id }
            return id
        }
        if !loom_fprint_call(id, member, device) { lock.withLock { replies.removeValue(forKey: id) }?(nil) }
    }

    private func nextID() -> UInt32 {
        lastID &+= 1
        return lastID
    }

    private func receive(_ kind: UInt32, id: UInt32, code: UInt32, text: String) {
        switch kind {
        case 1:
            lock.withLock { texts[id, default: []].append(text) }
        case 2:
            let (texts, reply) = lock.withLock { (self.texts.removeValue(forKey: id) ?? [], replies.removeValue(forKey: id)) }
            reply?(code == 1 ? texts : nil)
        case 3:
            lock.withLock { statuses.values.filter { lastSteps[$0.device] == id }.map(\.handler) }.forEach { $0(text, code == 1) }
        default:
            lock.withLock { Array(losses.values) }.forEach { $0() }
        }
    }
}
