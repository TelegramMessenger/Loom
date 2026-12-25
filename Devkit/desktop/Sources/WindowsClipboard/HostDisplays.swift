#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import HostInput
import PlatformServices
import PlatformWindows

final class HostDisplays: WindowsDisplaySource {
    typealias Listed = (monitor: WindowsMonitor, isActive: Bool)

    static let changes: HostObservers = HostObservers(start: { loom_displays_observe { HostDisplays.changes.notify() } })
    private static let lock = NSLock()
    private static var listed: [Listed] = []

    private let list: () -> [Listed]

    init(list: @escaping () -> [Listed] = HostDisplays.monitors) { self.list = list }

    func makeScreens() -> HostScreens {
        let store = WindowsScreens(source: self, windows: HostProcessShell())
        return HostScreens(store) { [list] in list().first(where: \.isActive).flatMap { store.screen(for: $0.monitor.bounds) } }
    }

    func currentMonitors() -> [WindowsMonitor] { list().map(\.monitor) }
    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation { Self.changes.add(handler) }

    static func monitors() -> [Listed] {
        lock.withLock {
            listed = []
            loom_displays_list { path, display in
                let bounds = WindowsRect(left: Int(display.left), top: Int(display.top), right: Int(display.right), bottom: Int(display.bottom))
                let work = WindowsRect(left: Int(display.work_left), top: Int(display.work_top), right: Int(display.work_right), bottom: Int(display.work_bottom))
                HostDisplays.listed.append((WindowsMonitor(devicePath: String(cString: path), bounds: bounds, workArea: work, dpi: Int(display.dpi),
                                                           refreshRate: Double(display.refresh), isPrimary: display.primary), display.active))
            }
            return listed
        }
    }
}
#endif
