import CLoomBridge
import Foundation
import LoomBridge

final class LoomAsepritePixels: @unchecked Sendable {
    private enum Place {
        case here([UInt8])
        case inSource(ArraySlice<UInt8>)
        case inRust(LoomBridgeObject, index: Int, count: Int)
    }

    static let empty = LoomAsepritePixels([])
    private static let lock = NSLock()
    private var place: Place

    init(_ bytes: [UInt8]) { place = .here(bytes) }
    init(_ slice: ArraySlice<UInt8>) { place = .inSource(slice) }
    init(_ object: LoomBridgeObject, index: Int, count: Int) { place = .inRust(object, index: index, count: count) }

    var isRead: Bool {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        if case .here = place { return true }
        return false
    }

    var rustObject: UInt64? {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        if case let .inRust(object, _, _) = place { return object.id }
        return nil
    }

    func bytes() -> [UInt8] {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let read: [UInt8]
        switch place {
        case let .here(bytes): return bytes
        case let .inSource(slice): read = Array(slice)
        case let .inRust(object, index, count):
            var buffer = [UInt8](repeating: 0, count: count)
            guard object.use({ loom_aseprite_frame($0, index, &buffer, count) }) else { return [] }
            read = buffer
        }
        place = .here(read)
        return read
    }
}
