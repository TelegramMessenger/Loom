#if os(Windows)
import CLoomHost
import WinSDK

final class NativeOwner: ClipboardOwner {
    private var window: HWND?

    var sequence: UInt32 { GetClipboardSequenceNumber() }

    var formats: [Format] {
        var ids = [UINT](repeating: 0, count: 64), count: UINT = 0
        while !GetUpdatedClipboardFormats(&ids, UINT(ids.count), &count) {
            guard Int(count) > ids.count else { return [] }
            ids = [UINT](repeating: 0, count: Int(count))
        }
        return ids.prefix(Int(count)).compactMap(Self.format)
    }

    private static func format(_ id: UINT) -> Format? {
        switch Int32(id) {
        case CF_UNICODETEXT: return .text
        case CF_HDROP: return .files
        case CF_DIB: return .bitmap
        default:
            var name = [WCHAR](repeating: 0, count: 256)
            let count = GetClipboardFormatNameW(id, &name, Int32(name.count))
            return count > 0 ? .named(String(decoding: name.prefix(Int(count)), as: UTF16.self)) : nil
        }
    }

    private static func id(_ format: Format) -> UINT {
        switch format {
        case .text: return UINT(CF_UNICODETEXT)
        case .files: return UINT(CF_HDROP)
        case .bitmap: return UINT(CF_DIB)
        case let .named(name): return RegisterClipboardFormatW(Array(name.utf16) + [0])
        }
    }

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

    func close() -> Bool {
        defer {
            if let window { DestroyWindow(window) }
            window = nil
        }
        return CloseClipboard() && (window == nil || GetClipboardOwner() == window)
    }

    func empty() -> Bool { EmptyClipboard() }

    func size(_ format: Format) -> Int { loom_clipboard_size(Self.id(format)) }

    func read(_ format: Format, count: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: count)
        return loom_read_bytes(Self.id(format), &bytes, count) ? bytes : nil
    }

    func publish(_ format: Format, bytes: [UInt8]) -> Bool {
        loom_write_bytes(Self.id(format), bytes, bytes.count)
    }
}
#endif
