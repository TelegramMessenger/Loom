#if os(Windows)
import CLoomHost
import WinSDK

final class NativeOwner: ClipboardOwner {
    private var window: HWND?

    var sequence: UInt32 { GetClipboardSequenceNumber() }

    func open(writing: Bool) -> Bool {
        guard writing else { return OpenClipboard(nil) }
        let name = Array("STATIC".utf16) + [0]
        guard let handle = CreateWindowExW(0, name, nil, 0, 0, 0, 0, 0, nil, nil, nil, nil) else { return false }
        guard OpenClipboard(handle) else {
            DestroyWindow(handle)
            return false
        }
        window = handle
        return true
    }

    func close() -> UInt32? {
        defer {
            if let window { DestroyWindow(window) }
            window = nil
        }
        guard CloseClipboard() else { return nil }
        let completed = sequence
        guard window == nil || GetClipboardOwner() == window else { return nil }
        return completed
    }

    func empty() -> Bool { EmptyClipboard() }

    func size(_ format: Format) -> Int { loom_clipboard_size(format.rawValue) }

    func read(_ format: Format, count: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: count)
        return loom_read_bytes(format.rawValue, &bytes, count) ? bytes : nil
    }

    func publish(_ format: Format, bytes: [UInt8]) -> Bool {
        loom_write_bytes(format.rawValue, bytes, bytes.count)
    }
}
#endif
