import CLoomHost
import Foundation
import HostInput
import PlatformLinux
import PlatformServices

final class HostMonitors: LinuxDisplaySource {
    private static let changes = HostObservers()
    private static let lock = NSLock()
    private static var listed: [LinuxMonitor] = []

    private init() {}

    static func connect() -> HostMonitors? {
        loom_monitors_observe { HostMonitors.changes.notify() } ? HostMonitors() : nil
    }

    func currentMonitors() -> [LinuxMonitor] {
        Self.lock.withLock {
            Self.listed = []
            loom_monitors_list { name, found in
                HostMonitors.listed.append(LinuxMonitor(
                    name: String(cString: name), geometry: LinuxRect(found.bounds), workArea: LinuxRect(found.work),
                    scale: found.scale, refreshRate: found.refresh, isPrimary: found.primary))
            }
            return Self.listed
        }
    }

    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation { Self.changes.add(handler) }
}

extension LinuxDisplaySource {
    func makeScreens(front: @escaping () -> LoomArea = loom_monitors_front) -> HostScreens {
        let store = LinuxScreens(source: self)
        return HostScreens(store) {
            let area = LinuxRect(front())
            return area.isEmpty ? nil : store.screen(for: area)
        }
    }
}

private extension LinuxRect {
    init(_ area: LoomArea) { self.init(x: area.x, y: area.y, width: area.width, height: area.height) }
}
