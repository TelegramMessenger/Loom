#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformServices
import PlatformWindows

final class HostNetwork: WindowsNetworkSource {
    private static let lock = NSLock()
    private static var lastID = 0
    private static var handlers: [Int: () -> Void] = [:]

    func currentNetworkState() -> WindowsNetworkState? {
        defer { loom_host_signal() }
        let network = loom_network_state()
        guard network.known else { return nil }
        return WindowsNetworkState(connectivity: WindowsConnectivity(rawValue: network.connectivity), cost: WindowsConnectionCost(rawValue: network.cost))
    }

    func observeNetworkChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id = Self.lock.withLock { () -> Int in
            Self.lastID += 1
            Self.handlers[Self.lastID] = handler
            return Self.lastID
        }
        loom_network_observe { HostNetwork.changed() }
        loom_host_signal()
        return PlatformBlockObservation { Self.lock.withLock { Self.handlers[id] = nil } }
    }

    static func changed() {
        for handler in lock.withLock({ Array(handlers.values) }) { handler() }
        loom_host_signal()
    }
}
#endif
