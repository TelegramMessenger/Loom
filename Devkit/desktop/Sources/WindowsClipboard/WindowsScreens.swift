#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformServices
import PlatformWindows

final class WindowsScreens: PlatformScreens, PlatformWindowInspecting {
    typealias Listed = (monitor: WindowsMonitor, isActive: Bool)

    private static let listing = NSLock()
    private static var listed: [Listed] = []
    private static weak var followed: WindowsScreens?

    private let list: () -> [Listed]
    private let lock = NSLock()
    private var last: [PlatformScreen] = []
    private var lastID = 0
    private var handlers: [Int: () -> Void] = [:]

    init(list: @escaping () -> [Listed] = WindowsScreens.monitors) { self.list = list }

    var all: [PlatformScreen] { WindowsDisplayLayout(list().map(\.monitor)).screens }

    var main: PlatformScreen? {
        let monitors = list()
        let layout = WindowsDisplayLayout(monitors.map(\.monitor))
        return monitors.first(where: \.isActive).flatMap { layout.screen(for: $0.monitor.bounds) } ?? layout.screens.first
    }

    func inspectWindow(number: Int) -> PlatformWindowInfo? {
        PlatformScreensStore<WindowsDisplayLayout>(source: CurrentMonitors(list().map(\.monitor)), windows: HostProcessShell()).inspectWindow(number: number)
    }

    func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation {
        let screens = all
        let id = lock.withLock {
            if handlers.isEmpty { last = screens }
            lastID += 1
            handlers[lastID] = handler
            return lastID
        }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.handlers[id] = nil } }
    }

    func follow() {
        Self.followed = self
        loom_displays_observe { WindowsScreens.followed?.changed() }
    }

    func changed() {
        let screens = all
        let ids = lock.withLock { () -> [Int] in
            guard screens != last else { return [] }
            last = screens
            return handlers.keys.sorted()
        }
        for id in ids { lock.withLock { handlers[id] }?() }
    }

    static func monitors() -> [Listed] {
        listing.withLock {
            listed = []
            loom_displays_list { path, display in
                let bounds = WindowsRect(left: Int(display.left), top: Int(display.top), right: Int(display.right), bottom: Int(display.bottom))
                let work = WindowsRect(left: Int(display.work_left), top: Int(display.work_top), right: Int(display.work_right), bottom: Int(display.work_bottom))
                WindowsScreens.listed.append((WindowsMonitor(devicePath: String(cString: path), bounds: bounds, workArea: work, dpi: Int(display.dpi),
                                                             refreshRate: Double(display.refresh), isPrimary: display.primary), display.active))
            }
            return listed
        }
    }
}

private final class CurrentMonitors: WindowsDisplaySource {
    private let monitors: [WindowsMonitor]

    init(_ monitors: [WindowsMonitor]) { self.monitors = monitors }

    func currentMonitors() -> [WindowsMonitor] { monitors }
    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
}
#endif
