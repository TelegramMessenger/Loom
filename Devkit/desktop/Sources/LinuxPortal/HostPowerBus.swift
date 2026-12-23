import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices

final class HostPowerBus: UPowerBus {
    static let shared = HostPowerBus()
    private let lock = NSLock()
    private var device: UPowerDisplayDevice?
    private var generation: UInt64 = 0
    private var lastID: UInt64 = 0
    private var observers: [UInt64: (start: Bool, notify: () -> Void)] = [:]

    private init() {}

    func readDisplayDevice(_ reply: @escaping (UPowerDisplayDevice?) -> Void) {
        let value = lock.withLock { device }
        reply(value)
        if value != nil { HostMainQueue.wake() }
    }

    func onDisplayDeviceChange(_ handler: @escaping () -> Void) -> PlatformObservation {
        observe(start: false, handler)
    }

    func onServiceStart(_ handler: @escaping () -> Void) -> PlatformObservation {
        observe(start: true, handler)
    }

    private func observe(start: Bool, _ handler: @escaping () -> Void) -> PlatformObservation {
        let id = lock.withLock {
            lastID &+= 1
            if observers.isEmpty {
                generation = lastID
                loom_power_observe(generation) { id, known, present, percentage in
                    HostPowerBus.shared.update(id, known ? UPowerDisplayDevice(isPresent: present, percentage: percentage) : nil)
                }
            }
            observers[lastID] = (start, handler)
            return lastID
        }
        return PlatformBlockObservation { [self] in
            lock.withLock {
                observers[id] = nil
                if observers.isEmpty {
                    loom_power_stop()
                    device = nil
                }
            }
        }
    }

    private func update(_ id: UInt64, _ value: UPowerDisplayDevice?) {
        let handlers: [() -> Void] = lock.withLock {
            guard generation == id, !observers.isEmpty, value != device else { return [] }
            let started = device == nil && value != nil
            device = value
            return observers.values.filter { $0.start == started }.map(\.notify)
        }
        handlers.forEach { $0() }
    }
}
