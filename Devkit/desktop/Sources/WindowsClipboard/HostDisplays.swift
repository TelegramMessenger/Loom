#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import HostInput
import PlatformServices
import PlatformWindows

final class HostDisplays: WindowsDisplaySource {
    typealias Listed = (monitor: WindowsMonitor, isActive: Bool)

    static let changes: HostObservers = HostObservers(start: {
        loom_displays_observe {
            HostDisplays.place()
            HostDisplays.changes.notify()
        }
    })
    private static var placement: PlatformObservation?
    private static let lock = NSLock()
    private static var listed: [(entry: Listed, device: Int)] = []

    private let list: () -> [Listed]

    init(list: @escaping () -> [Listed] = HostDisplays.monitors) { self.list = list }

    func makeScreens() -> HostScreens {
        let store = WindowsScreens(source: self, windows: HostProcessShell())
        return HostScreens(store, capturesWithoutAsking: true) { [list] in
            list().first(where: \.isActive).flatMap { store.screen(for: $0.monitor.bounds) }
        }
    }

    func currentMonitors() -> [WindowsMonitor] { list().map(\.monitor) }
    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation { Self.changes.add(handler) }

    static func follow() {
        place()
        placement = changes.add {}
    }

    private static func place() {
        let monitors = Self.monitors().map(\.monitor)
        let layout = WindowsDisplayLayout(monitors)
        loom_displays_reset()
        guard Set(layout.screens.map(\.backingScaleFactor)).count > 1, let top = layout.screens.first?.frame.maxY else { return }
        func place(_ frame: CGRect) -> LoomWindowPlace {
            LoomWindowPlace(state: 0, x: Float(frame.minX), y: Float(top - frame.maxY), width: Float(frame.width), height: Float(frame.height))
        }
        for screen in layout.screens {
            guard let bounds = monitors.map(\.bounds).first(where: { layout.screen(for: $0) == screen }) else { continue }
            loom_displays_place(Int32(bounds.left), Int32(bounds.top), Float(screen.backingScaleFactor), place(screen.frame), place(screen.visibleFrame))
        }
    }

    static func monitors() -> [Listed] { numbered().map(\.entry) }

    static func monitorsOfDisplayDevices() -> [WindowsMonitor?] {
        let monitors = numbered().filter { $0.device >= 0 }
        var devices = [WindowsMonitor?](repeating: nil, count: (monitors.map(\.device).max() ?? -1) + 1)
        for monitor in monitors { devices[monitor.device] = monitor.entry.monitor }
        return devices
    }

    private static func numbered() -> [(entry: Listed, device: Int)] {
        lock.withLock {
            listed = []
            loom_displays_list { path, display in
                let bounds = WindowsRect(left: Int(display.left), top: Int(display.top), right: Int(display.right), bottom: Int(display.bottom))
                let work = WindowsRect(left: Int(display.work_left), top: Int(display.work_top), right: Int(display.work_right), bottom: Int(display.work_bottom))
                let monitor = WindowsMonitor(devicePath: String(cString: path), bounds: bounds, workArea: work, dpi: Int(display.dpi),
                                             refreshRate: Double(display.refresh), isPrimary: display.primary)
                HostDisplays.listed.append(((monitor, display.active), Int(display.device)))
            }
            return listed
        }
    }
}
#endif
