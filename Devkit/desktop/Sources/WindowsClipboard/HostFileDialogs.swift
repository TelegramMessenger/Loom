#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformWindows

final class HostFileDialogs: WindowsFileDialogDriver {
    private struct Shown {
        let completion: (WindowsFileDialogResponse) -> Void
        var paths: [String] = []
    }

    private final class Session: WindowsFileDialogSession {
        private let id: UInt32
        init(_ id: UInt32) { self.id = id }
        func cancel() { loom_dialog_cancel(id) }
    }

    private static let lock = NSLock()
    private static var lastID: UInt32 = 0
    private static var shown: [UInt32: Shown] = [:]

    static var openCount: Int { lock.withLock { shown.count } }

    func present(_ request: WindowsFileDialogRequest, completion: @escaping (WindowsFileDialogResponse) -> Void) -> WindowsFileDialogSession? {
        let id = Self.lock.withLock { () -> UInt32 in
            Self.lastID &+= 1
            Self.shown[Self.lastID] = Shown(completion: completion)
            return Self.lastID
        }
        let filters = request.filters.flatMap { [$0.name, $0.pattern] }.joined(separator: "\n")
        let started = loom_dialog_show(id, request.mode == .save, request.ownerWindowHandle ?? 0, request.options.rawValue, request.title ?? "",
                                       request.okButtonLabel ?? "", request.initialDirectory ?? "", request.fileName ?? "",
                                       request.defaultExtension ?? "", filters) { id, kind, text in
            HostFileDialogs.receive(id, kind, String(cString: text))
        }
        if !started { Self.lock.withLock { Self.shown[id] = nil } }
        return started ? Session(id) : nil
    }

    private static func receive(_ id: UInt32, _ kind: UInt32, _ text: String) {
        if kind == 0 { return lock.withLock { shown[id]?.paths.append(text) } }
        guard let dialog = lock.withLock({ shown.removeValue(forKey: id) }) else { return }
        switch kind {
        case 1: dialog.completion(.chosen(dialog.paths))
        case 2: dialog.completion(.cancelled)
        default: dialog.completion(.failed)
        }
    }
}
#endif
