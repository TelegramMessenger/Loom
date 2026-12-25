#if LOOM_PLATFORM_SERVICES
import Foundation
import PlatformWindows

final class ClipboardTransport: WindowsClipboardTransport {
    private static let marks: [WindowsClipboardFormat] = [.excludeFromMonitor, .canIncludeInHistory, .canUploadToCloud]
    private static let known = Dictionary(uniqueKeysWithValues: (marks + [.concealedMarker, .html, .rtf, .png, .jpeg, .jpegMIME, .tiff, .pdf, .url]).compactMap { format -> (String, WindowsClipboardFormat)? in
        guard case let .registered(name) = format else { return nil }
        return (name.lowercased(), format)
    })
    private static let terminated: Set<WindowsClipboardFormat> = [.html, .rtf, .excludeFromMonitor, .concealedMarker]
    private let board: Clipboard

    init(_ board: Clipboard) { self.board = board }

    var sequenceNumber: UInt32 { UInt32(truncatingIfNeeded: board.changeCount) }

    func availableFormats() -> [WindowsClipboardFormat] {
        let formats = board.formats
        return (formats + (Self.isLinkAlone(formats) ? [.text] : [])).map(Self.format)
    }

    func read(_ format: WindowsClipboardFormat) -> Data? {
        let source = format == .unicodeText && Self.isLinkAlone(board.formats) ? .url : Self.format(format)
        guard var bytes = source.flatMap(board.read) else { return nil }
        if Self.terminated.contains(format) { while bytes.last == 0 { bytes.removeLast() } }
        return Data(bytes)
    }

    func write(_ entries: [WindowsClipboardEntry], expecting sequence: UInt32?) -> Bool {
        var marks: [(format: Format, bytes: [UInt8])] = [], offers = marks
        for entry in entries {
            guard let format = Self.format(entry.format) else { return false }
            let bytes = Array(entry.data) + (Self.terminated.contains(entry.format) ? [0] : [])
            if Self.marks.contains(entry.format) { marks.append((format, bytes)) } else { offers.append((format, bytes)) }
        }
        if Self.isLinkAlone(offers.map(\.format)), let link = offers.first(where: { $0.format == .url }) {
            offers.append((.text, link.bytes))
        }
        return board.publish(marks + offers, expecting: sequence)
    }

    private static func isLinkAlone(_ formats: [Format]) -> Bool { formats.contains(.url) && !formats.contains(.text) }

    private static func format(_ format: Format) -> WindowsClipboardFormat {
        switch format {
        case .text: return .unicodeText
        case .files: return .dropFiles
        case .bitmap: return .dib
        case let .named(name): return known[name.lowercased()] ?? .registered(name)
        }
    }

    private static func format(_ format: WindowsClipboardFormat) -> Format? {
        switch format {
        case .unicodeText: return .text
        case .dropFiles: return .files
        case .dib: return .bitmap
        case let .registered(name): return .named(name)
        case .text, .dibV5: return nil
        }
    }
}
#endif
