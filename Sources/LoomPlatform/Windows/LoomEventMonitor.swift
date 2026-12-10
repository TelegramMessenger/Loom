#if os(Windows)
import Foundation

extension LoomInputEvent {
    public struct EventTypeMask: OptionSet, Hashable {
        public let rawValue: UInt64

        public init(rawValue: UInt64) {
            self.rawValue = rawValue
        }

        public init(_ type: EventType) {
            switch type {
            case .leftMouseDown: self = .leftMouseDown
            case .leftMouseDragged: self = .leftMouseDragged
            case .leftMouseUp: self = .leftMouseUp
            case .rightMouseDown: self = .rightMouseDown
            case .scrollWheel: self = .scrollWheel
            case .magnify: self = .magnify
            case .rotate: self = .rotate
            case .keyDown: self = .keyDown
            case .keyUp: self = .keyUp
            case .mouseMoved: self = .mouseMoved
            case .mouseExited: self = .mouseExited
            }
        }

        public static let leftMouseDown = EventTypeMask(rawValue: 1 << 0)
        public static let leftMouseDragged = EventTypeMask(rawValue: 1 << 1)
        public static let leftMouseUp = EventTypeMask(rawValue: 1 << 2)
        public static let rightMouseDown = EventTypeMask(rawValue: 1 << 3)
        public static let scrollWheel = EventTypeMask(rawValue: 1 << 4)
        public static let magnify = EventTypeMask(rawValue: 1 << 5)
        public static let rotate = EventTypeMask(rawValue: 1 << 6)
        public static let keyDown = EventTypeMask(rawValue: 1 << 7)
        public static let keyUp = EventTypeMask(rawValue: 1 << 8)
        public static let mouseMoved = EventTypeMask(rawValue: 1 << 9)
        public static let mouseExited = EventTypeMask(rawValue: 1 << 10)
    }

    private final class Monitor {
        let mask: EventTypeMask
        let handler: (LoomInputEvent) -> LoomInputEvent?

        init(mask: EventTypeMask, handler: @escaping (LoomInputEvent) -> LoomInputEvent?) {
            self.mask = mask
            self.handler = handler
        }
    }

    private static var monitors: [Monitor] = []

    public static func addLocalMonitorForEvents(matching mask: EventTypeMask, handler: @escaping (LoomInputEvent) -> LoomInputEvent?) -> Any? {
        let monitor = Monitor(mask: mask, handler: handler)
        monitors.append(monitor)
        return monitor
    }

    public static func removeMonitor(_ monitor: Any) {
        guard let monitor = monitor as? Monitor else { return }
        monitors.removeAll { $0 === monitor }
    }

    package static func filter(_ event: LoomInputEvent) -> LoomInputEvent? {
        var current = event
        for monitor in monitors where monitor.mask.contains(EventTypeMask(current.type)) {
            guard let next = monitor.handler(current) else { return nil }
            current = next
        }
        return current
    }
}
#endif
